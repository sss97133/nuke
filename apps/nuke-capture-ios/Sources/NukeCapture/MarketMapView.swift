// The map is a spatial and temporal query lens. ZIP polygons lead the visual;
// counties partition indexed reads behind the canvas. Historical location
// evidence is not a claim of present inventory, seller residence or a sale.

import SwiftUI
@preconcurrency import MapKit
import Charts

struct CountySelection: Identifiable {
    let fips: String
    var id: String { fips }
}

struct MarketMapView: View {
    @Binding var query: String
    @Binding var selectedZIP: String?
    let searchingArea: Bool
    let searchAll: () -> Void
    @Binding var listingScope: MapListingQuery
    let listingSubmission: Int

    private var typedZIP: String? { CountyLocationRow.zip(query) }

    var body: some View {
        if selectedZIP != nil || (typedZIP != nil && listingScope == MapListingQuery()) {
            CountyZIPDrill(query: $query, selectedZIP: $selectedZIP, searchingArea: searchingArea, searchAll: searchAll,
                           showListings: { zip in
                               if listingScope.zip != zip { listingScope.selectZIP(zip) }
                               selectedZIP = nil; query = ""
                           })
                .onAppear { if selectedZIP == nil, let typedZIP, CountyEvidenceSummary.zipCounties[typedZIP] != nil { selectedZIP = typedZIP } }
        } else {
            ListingMapView(scope: $listingScope, submission: listingSubmission) { zip in
                query = zip; selectedZIP = zip
            }
        }
    }
}

// County-tagged public observations are a different grain from the map snapshot.
// Fold a bounded set on-device, preserving absent/conflicting source ZIPs.
struct CountyLocationRow: Decodable, Identifiable {
    let id: UUID
    let observed_at: String?
    let source_type: String?
    let source_platform: String?
    let source_url: String?
    let postal_code: String?
    let county_fips: String?
    let city: String?
    let precision: String?
    let confidence: Double?
    let vehicles: VehicleHeaderRow
    let isEligible: Bool

    // Parse once during decoding, rather than repeatedly during sorting/panning.
    let observedDate: Date?
    var auctionClock = AuctionLocationClock.pending
    enum CodingKeys: String, CodingKey {
        case id, observed_at, source_type, source_platform, source_url, postal_code, county_fips, city, precision, confidence, vehicles
    }
    private enum EligibilityKeys: String, CodingKey { case status, deleted_at }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        observed_at = try c.decodeIfPresent(String.self, forKey: .observed_at)
        source_type = try c.decodeIfPresent(String.self, forKey: .source_type)
        source_platform = try c.decodeIfPresent(String.self, forKey: .source_platform)
        source_url = try c.decodeIfPresent(String.self, forKey: .source_url)
        postal_code = try c.decodeIfPresent(String.self, forKey: .postal_code)
        county_fips = try c.decodeIfPresent(String.self, forKey: .county_fips)
        city = try c.decodeIfPresent(String.self, forKey: .city)
        precision = try c.decodeIfPresent(String.self, forKey: .precision)
        confidence = try c.decodeIfPresent(Double.self, forKey: .confidence)
        vehicles = try c.decode(VehicleHeaderRow.self, forKey: .vehicles)
        let eligibility = try c.nestedContainer(keyedBy: EligibilityKeys.self, forKey: .vehicles)
        // Both nullable fields must be supplied. A malformed response is a read
        // failure, rather than silently admitting an unknown vehicle state.
        for key in [EligibilityKeys.status, .deleted_at] where !eligibility.contains(key) {
            throw DecodingError.keyNotFound(key, .init(codingPath: eligibility.codingPath,
                debugDescription: "Missing vehicle eligibility field"))
        }
        let status = try eligibility.decodeIfPresent(String.self, forKey: .status)
        let deleted = try eligibility.decodeIfPresent(String.self, forKey: .deleted_at)
        isEligible = deleted == nil && !["deleted", "merged", "rejected", "duplicate"].contains(status ?? "")
        observedDate = observed_at.flatMap { Self.fractionalDate.date(from: $0) ?? Self.plainDate.date(from: $0) }
    }
    private static let fractionalDate: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return f
    }()
    private static let plainDate = ISO8601DateFormatter()

    static func zip(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = value.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 1 || (parts.count == 2 && parts[1].count == 4),
              parts[0].count == 5,
              parts.allSatisfy({ $0.allSatisfy { $0 >= "0" && $0 <= "9" } }) else { return nil }
        return String(parts[0])
    }
}

// Auction dates belong to a source episode, not a vehicle snapshot or intake.
// The existing public graph supplies these records; no clock is inferred from
// observed_at, scraped_at, model year, another relisting, or a sale price.
struct AuctionClockRecord: Decodable {
    let id: UUID
    let vehicle_id: UUID
    let source_url: String?
    let ended_at: String?
    let event_type: String?
}

struct AuctionClockParent: Decodable {
    let id: UUID
    let status: String?
    let deleted_at: String?
    let auction_events: [AuctionClockRecord]
    let vehicle_events: [AuctionClockRecord]
    let bat_listings: [AuctionClockRecord]
}

struct AuctionLocationClock {
    let date: Date? // Calendar day, UTC. Midnight legacy dates stay on that day.
    let evidenceIDs: [UUID]
    let note: String
    static let pending = Self(date: nil, evidenceIDs: [], note: "Auction dates not read")
    static var calendar: Calendar {
        var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(secondsFromGMT: 0)!; return c
    }
    private static let dayFormatter: DateFormatter = {
        let f = DateFormatter(); f.calendar = calendar; f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = calendar.timeZone; f.dateFormat = "yyyy-MM-dd"; f.isLenient = false; return f
    }()
    private static let timestamp = ISO8601DateFormatter()
    private static let fractionalTimestamp: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return f
    }()
    static func day(_ raw: String) -> Date? {
        if raw.count == 10, let date = dayFormatter.date(from: raw), dayFormatter.string(from: date) == raw { return date }
        guard let instant = fractionalTimestamp.date(from: raw) ?? timestamp.date(from: raw) else { return nil }
        return calendar.startOfDay(for: instant)
    }
    static func label(_ date: Date) -> String {
        var style = Date.FormatStyle(date: .abbreviated, time: .omitted); style.timeZone = calendar.timeZone
        return date.formatted(style)
    }
    static func sourceKey(_ raw: String?) -> String? {
        guard let raw, let url = URL(string: raw.trimmingCharacters(in: .whitespacesAndNewlines)),
              ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
              url.user == nil, url.password == nil, url.port == nil, let host = url.host?.lowercased() else { return nil }
        let domain = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        let path = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !path.isEmpty else { return nil }
        // The ZIP reader folds BaT slugs and preserves Cars & Bids auction ID case.
        // Both venues ignore tracking queries. Other sources can use a query to identify a lot.
        if domain == "bringatrailer.com", path.hasPrefix("listing/") {
            return domain + "/" + path.lowercased()
        }
        if domain == "carsandbids.com", path.hasPrefix("auctions/") {
            return domain + "/" + path
        }
        return domain + "/" + path + (url.query.map { "?" + $0 } ?? "")
    }
    static func resolve(_ row: CountyLocationRow, parent: AuctionClockParent?) -> Self {
        func unknown(_ note: String, _ ids: [UUID] = []) -> Self { Self(date: nil, evidenceIDs: ids, note: note) }
        guard row.source_type == "listing", let key = sourceKey(row.source_url) else { return unknown("No auction source link") }
        guard let parent, parent.id == row.vehicles.id, parent.deleted_at == nil,
              !["deleted", "merged", "rejected", "duplicate"].contains(parent.status ?? "") else { return unknown("Auction records unavailable") }
        // Refuse a possible embedded transport cap instead of choosing from a
        // partial episode history. Parent IDs themselves are read in full.
        guard [parent.auction_events.count, parent.vehicle_events.count, parent.bat_listings.count].allSatisfy({ $0 < 1_000 }) else {
            return unknown("Auction history exceeds embedded reader coverage")
        }
        let matches = (parent.auction_events + parent.bat_listings
            + parent.vehicle_events.filter { $0.event_type == "auction" }).filter {
            $0.vehicle_id == row.vehicles.id && sourceKey($0.source_url) == key
        }
        let ids = matches.map(\.id).sorted { $0.uuidString < $1.uuidString }
        guard !matches.isEmpty else { return unknown("No matching auction episode") }
        let rawDates = matches.compactMap(\.ended_at).filter { !$0.isEmpty }
        let dates = rawDates.compactMap(day)
        guard dates.count == rawDates.count else { return unknown("Invalid auction date", ids) }
        let days = Set(dates)
        guard days.count <= 1 else { return unknown("Conflicting auction dates", ids) }
        guard let date = days.first else { return unknown("Auction close date unrecorded", ids) }
        return Self(date: date, evidenceIDs: ids, note: "Source-linked auction close · UTC day")
    }
}

struct AuctionClockCoverage {
    let first: Date?
    let last: Date?
    let datedVehicles: Int
    let undatedVehicles: Int
    init(rows: [CountyLocationRow]) {
        let dates = rows.compactMap { $0.auctionClock.date }
        first = dates.min(); last = dates.max()
        let dated = Set(rows.filter { $0.auctionClock.date != nil }.map { $0.vehicles.id })
        datedVehicles = dated.count
        undatedVehicles = Set(rows.map { $0.vehicles.id }).subtracting(dated).count
    }
}

struct CountyVehicleEvidence: Identifiable {
    let vehicle: VehicleHeaderRow
    let observations: [CountyLocationRow]
    var id: UUID { vehicle.id }
}

struct CountyZIPGroup: Identifiable {
    let id: String
    let label: String
    let isZIP: Bool
    let vehicles: [CountyVehicleEvidence]
}

struct MapObservationWindow: Hashable {
    let start: Date?
    let end: Date? // Exclusive; a date-only selection includes the entire last day.
    static let all = Self(start: nil, end: nil)
    var label: String {
        guard let start, let end else { return "All time" }
        let lastDay = end.addingTimeInterval(-1)
        return "\(AuctionLocationClock.label(start)) – \(AuctionLocationClock.label(lastDay))"
    }
    func includes(_ row: CountyLocationRow) -> Bool {
        if start == nil && end == nil { return true }
        guard let date = row.auctionClock.date else { return false }
        return start.map { date >= $0 } != false && end.map { date < $0 } != false
    }
}

enum GeographicScale: String {
    case state = "State", county = "County", zip = "ZIP", street = "Street / address"
    case building = "Building", parking = "Parking space"
    var needsPreciseEvidence: Bool { self == .street || self == .building || self == .parking }
    static func forSpan(_ longitude: Double) -> Self {
        if longitude > 14 { return .state }
        if longitude > 2 { return .county }
        if longitude > 0.015 { return .zip }
        if longitude > 0.001 { return .street }
        if longitude > 0.0002 { return .building }
        return .parking
    }
}

struct CountyEvidenceSummary {
    let groups: [CountyZIPGroup]
    let vehicleCount: Int
    let zipVehicleCount: Int

    static let zipCounties: [String: String] = {
        // Same public crosswalk already used by the map subsystem. It names one
        // county per ZIP; it is not a ZIP polygon or an exact boundary assertion.
        guard let url = Bundle.main.url(forResource: "zip2fips", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let mapping = try? JSONDecoder().decode([String: String].self, from: data) else { return [:] }
        return mapping
    }()

    init(rows: [CountyLocationRow], fips: String, make: String?, crosswalk: [String: String],
         countyZIPs: [String: Set<String>] = [:]) {
        var buckets: [String: [CountyLocationRow]] = [:]
        var allVehicles = Set<UUID>(); var zipVehicles = Set<UUID>()
        for row in rows {
            if let make, row.vehicles.make?.trimmingCharacters(in: .whitespacesAndNewlines).caseInsensitiveCompare(make) != .orderedSame { continue }
            allVehicles.insert(row.vehicles.id)
            let key: String
            if let zip = CountyLocationRow.zip(row.postal_code), let county = crosswalk[zip] {
                // A ZCTA can span counties. Prefer the actual intersecting area
                // membership over the single-county postal crosswalk.
                let partition = row.county_fips ?? fips
                if countyZIPs[partition]?.contains(zip) ?? (county == partition) { key = zip; zipVehicles.insert(row.vehicles.id) }
                else { key = "conflict" }
            } else if row.postal_code?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty != false {
                key = "missing"
            } else { key = "unresolved" }
            buckets[key, default: []].append(row)
        }
        vehicleCount = allVehicles.count; zipVehicleCount = zipVehicles.count
        groups = buckets.map { key, observations in
            let byVehicle = Dictionary(grouping: observations, by: { $0.vehicles.id })
            let vehicles = byVehicle.values.map { evidence -> CountyVehicleEvidence in
                let sorted = evidence.sorted {
                    let a = $0.auctionClock.date ?? .distantPast; let b = $1.auctionClock.date ?? .distantPast
                    return a == b ? $0.id.uuidString < $1.id.uuidString : a > b
                }
                return CountyVehicleEvidence(vehicle: sorted[0].vehicles, observations: sorted)
            }.sorted {
                let a = $0.observations[0].auctionClock.date ?? .distantPast
                let b = $1.observations[0].auctionClock.date ?? .distantPast
                return a == b ? $0.id.uuidString < $1.id.uuidString : a > b
            }
            let label = key == "conflict" ? "ZIP / county conflict"
                : key == "missing" ? "No source ZIP"
                : key == "unresolved" ? "ZIP county unresolved" : "ZIP \(key)"
            return CountyZIPGroup(id: key, label: label, isZIP: key.count == 5, vehicles: vehicles)
        }.sorted {
            if $0.isZIP != $1.isZIP { return $0.isZIP }
            if $0.vehicles.count != $1.vehicles.count { return $0.vehicles.count > $1.vehicles.count }
            return $0.id < $1.id
        }
    }
}

struct CountyEvidenceBatch {
    let rows: [CountyLocationRow]
    let cursor: String?
    let complete: Bool

    static let pageSize = 1_000

    // A transport page is not a dataset limit. The caller publishes successful
    // pages, retaining its cursor across failures, and continues until a SHORT
    // page (fewer rows than requested): that is the last one, so no extra empty
    // round trip is needed. An empty page also finishes.
    static func read(after cursor: String?, size: Int = pageSize,
                     fetch: (String?, Int) async throws -> [CountyLocationRow]) async throws -> Self {
        try Task.checkCancellation()
        let page = try await fetch(cursor, size)
        try Task.checkCancellation()
        guard let last = page.last else { return Self(rows: [], cursor: cursor, complete: true) }
        let next = last.id.uuidString.lowercased()
        guard cursor == nil || next > cursor! else { throw URLError(.cannotParseResponse) }
        // Advance with the last raw row even when every row is ineligible. A short
        // server page finishes the read, never an empty local cohort.
        return Self(rows: page.filter(\.isEligible), cursor: next, complete: page.count < size)
    }

    static func readAll(after cursor: String?,
                        fetch: (String?, Int) async throws -> [CountyLocationRow],
                        publish: @MainActor (Self) async throws -> Void) async throws {
        var next = cursor
        while true {
            let page = try await read(after: next, fetch: fetch)
            try Task.checkCancellation()
            try await publish(page)
            if page.complete { return }
            next = page.cursor
        }
    }
}

/// One row of public.map_zip_counts: distinct eligible vehicles per (county partition, ZIP, make).
struct ZIPCountRow: Decodable, Hashable {
    let county_fips: String?
    let zip: String
    let make: String?
    let vehicles: Int
}

/// Folds map_zip_counts rows into the same per-ZIP coloring the raw-row path produces
/// (CountyEvidenceSummary): make filter, and a ZIP only counts for a partition whose
/// ZCTA membership contains it (or, before geometry loads, whose crosswalk county matches).
enum ZIPCountFold {
    static func counts(_ rows: [ZIPCountRow], make: String?, crosswalk: [String: String],
                       countyZIPs: [String: Set<String>]) -> [String: Int] {
        var result: [String: Int] = [:]
        for row in rows where matches(row, make) {
            guard let zip = CountyLocationRow.zip(row.zip), let county = crosswalk[zip] else { continue }
            let partition = row.county_fips ?? ""
            guard countyZIPs[partition]?.contains(zip) ?? (county == partition) else { continue }
            result[zip, default: 0] += row.vehicles
        }
        return result
    }

    static func makeCounts(_ rows: [ZIPCountRow], visible: Set<String>) -> [ZIPActivityFold.Count] {
        var totals: [String: Int] = [:]; var names: [String: String] = [:]
        for row in rows {
            guard let zip = CountyLocationRow.zip(row.zip), visible.contains(zip),
                  let make = row.make?.trimmingCharacters(in: .whitespacesAndNewlines), !make.isEmpty else { continue }
            let key = make.lowercased()
            totals[key, default: 0] += row.vehicles
            if names[key] == nil { names[key] = make }
        }
        return totals.map { ZIPActivityFold.Count(id: $0.key, label: names[$0.key]!, count: $0.value) }
            .sorted { $0.count == $1.count ? $0.id < $1.id : $0.count > $1.count }
    }

    private static func matches(_ row: ZIPCountRow, _ make: String?) -> Bool {
        guard let make else { return true }
        return row.make?.trimmingCharacters(in: .whitespacesAndNewlines).caseInsensitiveCompare(make) == .orderedSame
    }

    /// PostgREST answers PGRST202 (HTTP 404) when the function is not deployed yet.
    static func isMissingFunction(_ error: Error) -> Bool {
        let text = String(describing: error)
        return text.contains("PGRST202") || text.contains("map_zip_counts") && text.contains("does not exist")
            || text.contains("Could not find the function")
    }
}

/// Coalesces re-projection requests to at most one per interval; the last request always fires.
struct ReprojectThrottle {
    let interval: TimeInterval
    private(set) var lastFire: Date?
    init(interval: TimeInterval = 1) { self.interval = interval }
    /// Seconds to wait before firing (0 = fire now, and the fire is recorded).
    mutating func delay(now: Date = Date()) -> TimeInterval {
        if let lastFire, now.timeIntervalSince(lastFire) < interval {
            return interval - now.timeIntervalSince(lastFire)
        }
        lastFire = now
        return 0
    }
    mutating func fired(at now: Date = Date()) { lastFire = now }
}

enum ZIPLocationReader {
    static func fetchCounts(fips: String) async throws -> [ZIPCountRow] {
        try await SupabaseService.client.rpc("map_zip_counts", params: ["p_fips": [fips]]).execute().value
    }

    private struct ActivityParams: Encodable, Sendable {
        let p_fips: [String]
        let p_start: String?
        let p_end: String?
    }

    /// public.map_zip_activity: vehicles with an auction close in `window` per ZIP, plus last-24h sold / new listings.
    /// A nil bound sends no window (only the 24h columns are meaningful).
    static func fetchActivity(fips: String, window: MapObservationWindow) async throws -> [ZIPActivityRow] {
        let formatter = ISO8601DateFormatter()
        let bounded = window.isServerEligible
        let params = ActivityParams(p_fips: [fips],
                                    p_start: bounded ? window.start.map { formatter.string(from: $0) } : nil,
                                    p_end: bounded ? window.end.map { formatter.string(from: $0) } : nil)
        return try await SupabaseService.client.rpc("map_zip_activity", params: params).execute().value
    }

    /// One page through public.map_county_observations: the rows a logged-out visitor sees, in the table read's
    /// shape. Signed in, the table read ran both tables' access policies per row (Clark County, 2026-11-13:
    /// 4.2 s a 1,000-row page against 42 ms through the reader), so a county took about 85 s on the owner's phone.
    /// Before the reader is deployed the table read answers.
    private struct CountyPageParams: Encodable, Sendable { let p_fips: String; let p_after: String?; let p_limit: Int }
    nonisolated(unsafe) private static var readerMissing = false

    static func fetch(fips: String, after: String?, size: Int) async throws -> [CountyLocationRow] {
        if !readerMissing {
            do {
                return try await SupabaseService.client
                    .rpc("map_county_observations", params: CountyPageParams(p_fips: fips, p_after: after, p_limit: size))
                    .execute().value
            } catch where ZIPCountFold.isMissingFunction(error) {
                readerMissing = true
                NSLog("NukeCapture map_county_observations unavailable; county pages use the table read")
            }
        }
        return try await fetchTable(fips: fips, after: after, size: size)
    }

    // Nonisolated network/decode work; only page publication returns to the UI.
    static func fetchTable(fips: String, after: String?, size: Int) async throws -> [CountyLocationRow] {
        var request = SupabaseService.client.from("vehicle_location_observations")
            .select("id,observed_at,source_type,source_platform,source_url,postal_code,county_fips,city,precision,confidence,vehicles!inner(id,year,make,model,trim,primary_image_url,city,state,status,deleted_at)")
            .eq("county_fips", value: fips).gte("confidence", value: 0.5)
        // Keep the access-controlled inner join on the server. Apply the same
        // deleted/status membership rule locally: filtering the embedded join
        // made the measured complete public read take 13.267s rather than 3.947s.
        if let after { request = request.gt("id", value: after) }
        return try await request.order("id", ascending: true).limit(size).execute().value
    }

    /// Date search needs only the named vehicles' listing witnesses. The public ZIP
    /// reader rechecks the exact observation IDs after the canonical clock resolves.
    static func datedListingWitnesses(vehicles: [UUID], counties: [String], window: MapObservationWindow) async throws -> [UUID] {
        let ids = vehicles.map { $0.uuidString.lowercased() }
        var rows: [CountyLocationRow] = []
        let pageSize = 250
        repeat {
            try Task.checkCancellation()
            var select = SupabaseService.client.from("vehicle_location_observations")
                .select("id,source_type,source_url,vehicles!inner(id,status,deleted_at)")
                .in("vehicle_id", values: ids).in("county_fips", values: counties)
                .eq("source_type", value: "listing").gte("confidence", value: 0.5)
            if let last = rows.last { select = select.gt("id", value: last.id.uuidString.lowercased()) }
            let page: [CountyLocationRow] = try await select.order("id").limit(pageSize).execute().value
            rows.append(contentsOf: page)
            if page.count < pageSize { break }
        } while true
        let parents = try await readClocks(rows: rows)
        return try rows.compactMap { original in
            guard original.isEligible, AuctionLocationClock.sourceKey(original.source_url) != nil else { return nil }
            guard let parent = parents[original.vehicles.id],
                  max(parent.auction_events.count, parent.vehicle_events.count, parent.bat_listings.count) < 1_000
            else { throw URLError(.cannotParseResponse) }
            var row = original
            row.auctionClock = AuctionLocationClock.resolve(row, parent: parent)
            return window.includes(row) ? row.id : nil
        }
    }

    static func readClocks(rows: [CountyLocationRow]) async throws -> [UUID: AuctionClockParent] {
        let ids = Set(rows.filter { $0.source_type == "listing" && AuctionLocationClock.sourceKey($0.source_url) != nil }
            .map { $0.vehicles.id.uuidString.lowercased() }).sorted()
        let chunks = stride(from: 0, to: ids.count, by: 125).map { Array(ids[$0..<min($0 + 125, ids.count)]) }
        return try await withThrowingTaskGroup(of: [AuctionClockParent].self) { group in
            var next = 0; var result: [UUID: AuctionClockParent] = [:]
            func enqueue() {
                let chunk = chunks[next]; next += 1
                group.addTask {
                    try Task.checkCancellation()
                    let page: [AuctionClockParent] = try await SupabaseService.client.from("vehicles")
                        .select("id,status,deleted_at,auction_events(id,vehicle_id,source_url,ended_at:auction_end_date),vehicle_events(id,vehicle_id,source_url,ended_at,event_type),bat_listings(id,vehicle_id,source_url:bat_listing_url,ended_at:auction_end_date)")
                        .in("id", values: chunk).limit(chunk.count).execute().value
                    let requested = Set(chunk)
                    guard page.count <= chunk.count, page.allSatisfy({ requested.contains($0.id.uuidString.lowercased()) }) else {
                        throw URLError(.cannotParseResponse)
                    }
                    return page
                }
            }
            for _ in 0..<min(4, chunks.count) { enqueue() }
            while let page = try await group.next() {
                try Task.checkCancellation()
                for parent in page {
                    guard result[parent.id] == nil else { throw URLError(.cannotParseResponse) }
                    result[parent.id] = parent
                }
                if next < chunks.count { enqueue() }
            }
            return result
        }
    }

}

final class ZIPAreaLabel: NSObject, MKAnnotation {
    let zip: String
    let coordinate: CLLocationCoordinate2D
    init(zip: String, coordinate: CLLocationCoordinate2D) { self.zip = zip; self.coordinate = coordinate }
}

struct CountyZIPGeometry {
    let outline: [MKOverlay]
    let rings: [[[Double]]]
    let bounds: MKMapRect

    static func county(_ fips: String) throws -> Self {
        guard let url = Bundle.main.url(forResource: "us-counties", withExtension: "geojson") else { throw URLError(.fileDoesNotExist) }
        let object = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
        guard let feature = (object?["features"] as? [[String: Any]])?.first(where: {
            ($0["id"] as? String) == fips || ($0["properties"] as? [String: Any])?["fips"] as? String == fips
        }), let geometry = feature["geometry"] as? [String: Any] else { throw URLError(.cannotParseResponse) }
        let polygons: [[[[Double]]]]
        if geometry["type"] as? String == "Polygon", let coordinates = geometry["coordinates"] as? [[[Double]]] {
            polygons = [coordinates]
        } else if let coordinates = geometry["coordinates"] as? [[[[Double]]]] { polygons = coordinates }
        else { throw URLError(.cannotParseResponse) }
        let rings = polygons.flatMap { polygon in polygon.enumerated().map { index, ring in
            // ESRI outer rings clockwise, holes counterclockwise.
            let signedArea = zip(ring, ring.dropFirst()).reduce(0.0) { $0 + $1.0[0] * $1.1[1] - $1.1[0] * $1.0[1] }
            return (signedArea > 0) == (index == 0) ? Array(ring.reversed()) : ring
        } }
        let decoded = try MKGeoJSONDecoder().decode(JSONSerialization.data(withJSONObject: feature))
        let outline = decoded.compactMap { $0 as? MKGeoJSONFeature }.flatMap(\.geometry).compactMap { $0 as? MKOverlay }
        for shape in outline { (shape as? MKShape)?.title = "county:\(fips)" }
        let bounds = outline.reduce(MKMapRect.null) { $0.union($1.boundingMapRect) }
        guard !bounds.isNull else { throw URLError(.cannotParseResponse) }
        return Self(outline: outline, rings: rings, bounds: bounds)
    }

    /// The county's ZCTA shapes, one GET from Nuke's own storage (scripts/map/build-tiles.mjs writes
    /// map-data/geo/v1/county/<fips>.geojson from the Census 2020 cartographic file: every ZCTA that touches the
    /// county, with GEOID, INTPTLAT and INTPTLON). No live Census query, no paging; the file is immutable and CDN-cached.
    static func areasURL(_ fips: String) -> URL {
        Config.supabaseURL.appendingPathComponent("storage/v1/object/public/map-data/geo/v1/county/\(fips).geojson")
    }

    /// ZIP shapes for one county. The GeoJSON is immutable, so a copy on this device is used before any network read;
    /// a copy that no longer parses is discarded and fetched again.
    func areas(fips: String) async throws -> (overlays: [MKOverlay], labels: [ZIPAreaLabel]) {
        try Task.checkCancellation()
        let disk = ZIPPolygonDiskCache.shared
        if let stored = disk.read(fips) {
            if let parsed = try? await Self.parseAreas(stored) { return parsed }
            disk.remove(fips)
        }
        try Task.checkCancellation()
        let request = URLRequest(url: Self.areasURL(fips), cachePolicy: .returnCacheDataElseLoad, timeoutInterval: 20)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        let parsed = try await Self.parseAreas(data)
        disk.write(data, fips: fips)   // only after it parsed
        return parsed
    }

    private static func parseAreas(_ data: Data) async throws -> (overlays: [MKOverlay], labels: [ZIPAreaLabel]) {
        var overlays: [MKOverlay] = []; var labels: [ZIPAreaLabel] = []; var seen = Set<String>()
        let decoded = try await Task.detached(priority: .userInitiated) { try MKGeoJSONDecoder().decode(data) }.value
        for case let feature as MKGeoJSONFeature in decoded {
            guard let properties = feature.properties,
                  let props = try JSONSerialization.jsonObject(with: properties) as? [String: Any],
                  let code = props["GEOID"] as? String, CountyLocationRow.zip(code) == code,
                  seen.insert(code).inserted else { throw URLError(.cannotParseResponse) }
            let shapes = feature.geometry.compactMap { $0 as? MKOverlay }
            guard !shapes.isEmpty, shapes.allSatisfy({ $0 is MKPolygon || $0 is MKMultiPolygon }) else {
                throw URLError(.cannotParseResponse)
            }
            for shape in shapes {
                (shape as? MKShape)?.title = code; overlays.append(shape)
            }
            if let rawLat = props["INTPTLAT"] as? String, let lat = Double(rawLat),
               let rawLon = props["INTPTLON"] as? String, let lon = Double(rawLon),
               CLLocationCoordinate2DIsValid(CLLocationCoordinate2D(latitude: lat, longitude: lon)) {
                labels.append(ZIPAreaLabel(zip: code, coordinate: CLLocationCoordinate2D(latitude: lat, longitude: lon)))
            }
        }
        return (overlays, labels)
    }
}

// Completed region reads are reused during this map session. Never cache a partial
// read as complete; a failed later page retains its last successful cursor.
actor ZIPMapReadCache {
    static let shared = ZIPMapReadCache()
    private var rows: [String: (Date, [CountyLocationRow])] = [:]
    private var geometry: [String: (CountyZIPGeometry, [MKOverlay], [ZIPAreaLabel])] = [:]
    private var counts: [String: (Date, [ZIPCountRow])] = [:]
    private var activity: [String: (Date, [ZIPActivityRow])] = [:]
    func getCounts(_ fips: String) -> [ZIPCountRow]? {
        guard let entry = counts[fips], Date().timeIntervalSince(entry.0) < 600 else { return nil }
        return entry.1
    }
    func putCounts(_ fips: String, _ value: [ZIPCountRow]) {
        if counts.count >= 24, let oldest = counts.min(by: { $0.value.0 < $1.value.0 })?.key { counts.removeValue(forKey: oldest) }
        counts[fips] = (Date(), value)
    }
    /// Activity includes the last 24 hours, so it is only reused for five minutes.
    func getActivity(_ fips: String, key: String) -> [ZIPActivityRow]? {
        guard let entry = activity["\(fips)|\(key)"], Date().timeIntervalSince(entry.0) < 300 else { return nil }
        return entry.1
    }
    func putActivity(_ fips: String, key: String, _ value: [ZIPActivityRow]) {
        if activity.count >= 24, let oldest = activity.min(by: { $0.value.0 < $1.value.0 })?.key { activity.removeValue(forKey: oldest) }
        activity["\(fips)|\(key)"] = (Date(), value)
    }
    func getGeometry(_ fips: String) -> (CountyZIPGeometry, [MKOverlay], [ZIPAreaLabel])? { geometry[fips] }
    func putGeometry(_ fips: String, _ boundary: CountyZIPGeometry, _ areas: [MKOverlay], _ labels: [ZIPAreaLabel]) {
        if geometry.count >= 8, let key = geometry.keys.sorted().first { geometry.removeValue(forKey: key) }
        geometry[fips] = (boundary, areas, labels)
    }
    func get(_ fips: String) -> [CountyLocationRow]? {
        guard let entry = rows[fips], Date().timeIntervalSince(entry.0) < 600 else { return nil }
        return entry.1
    }
    func put(_ fips: String, _ value: [CountyLocationRow]) {
        if rows.count >= 8, let oldest = rows.min(by: { $0.value.0 < $1.value.0 })?.key { rows.removeValue(forKey: oldest) }
        rows[fips] = (Date(), value)
    }
}

struct ZIPMapViewport {
    let counties: [String]
    let selectedCounties: [String]
    let bounds: MKMapRect
    var key: String { counties.sorted().joined(separator: ",") }
}

// Each indexed partition owns its cursor and completion boundary. Moving the
// camera cancels unwanted work, not successful pages or neighboring evidence.
@MainActor final class ZIPViewportReader: ObservableObject {
    struct Partition {
        var rows: [CountyLocationRow] = []
        var countRows: [ZIPCountRow]?
        var countsLoading = false
        /// map_zip_activity rows; `windowed` is valid for `activityKey`, the 24h columns always.
        var activityRows: [ZIPActivityRow]?
        var activityKey: String?
        var cursor: String?
        var complete = false
        var loading = false
        var clockLoading = false
        var failed = false
        var areas: [MKOverlay] = []
        var labels: [ZIPAreaLabel] = []
        var geometryComplete = false
        var geometryLoading = false
        var geometryFailed = false
    }
    @Published private(set) var partitions: [String: Partition] = [:]
    @Published private(set) var revision = 0
    /// nil until known; false once map_zip_counts answered "missing" (pre-migration fallback).
    @Published private(set) var countsAvailable: Bool?
    /// Same for map_zip_activity; windows fall back to raw reads when it is not deployed.
    @Published private(set) var activityAvailable: Bool?
    private var window = MapObservationWindow.all
    private var activeRead: Task<Void, Never>?
    private var generation = 0
    private var throttle = ReprojectThrottle(interval: 1)
    private var pendingBump: Task<Void, Never>?
    private var rowCounties = Set<String>()
    private var allowRawFallback = true

    private func change(_ fips: String, reproject: Bool = false, _ update: (inout Partition) -> Void) {
        var value = partitions[fips] ?? Partition()
        update(&value); partitions[fips] = value
        if reproject { requestReprojection() }
    }

    // Re-projection folds every loaded row; bump `revision` at most ~1/s while pages stream in.
    private func requestReprojection() {
        guard pendingBump == nil else { return }
        let wait = throttle.delay()
        if wait == 0 { revision += 1; return }
        pendingBump = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(Int(wait * 1_000)))
            guard let self else { return }
            self.pendingBump = nil; self.throttle.fired(); self.revision += 1
        }
    }

    /// `rows`: counties that need raw observations (ZIP drill-down, date windows, or no RPC).
    func read(_ counties: [String], rows: Set<String> = [], window: MapObservationWindow = .all,
              allowRawFallback: Bool = true) async {
        rowCounties = rows
        self.allowRawFallback = allowRawFallback
        self.window = window
        generation += 1
        let current = generation
        activeRead?.cancel()
        await activeRead?.value
        guard !Task.isCancelled, current == generation else { return }
        let task = Task { await readCounties(counties) }
        activeRead = task
        await withTaskCancellationHandler(operation: { await task.value }, onCancel: { task.cancel() })
    }

    private func readCounties(_ counties: [String]) async {
        // This is a concurrency bound, never a county or observation limit.
        await withTaskGroup(of: Void.self) { group in
            var next = 0
            func enqueue() {
                let fips = counties[next]; next += 1
                group.addTask { await self.readPartition(fips) }
            }
            for _ in 0..<min(4, counties.count) { enqueue() }
            while await group.next() != nil {
                if Task.isCancelled { group.cancelAll(); break }
                if next < counties.count { enqueue() }
            }
        }
        // Keep current screen partitions, however many it contains. Completed
        // offscreen reads also have the existing ten-minute session cache.
        if !Task.isCancelled {
            let wanted = Set(counties)
            partitions = partitions.filter { wanted.contains($0.key) }
        }
    }

    private func readPartition(_ fips: String) async {
        guard !Task.isCancelled else { return }
        async let records: Void = readEvidence(fips)
        async let boundaries: Void = readGeometry(fips)
        _ = await (records, boundaries)
    }

    private func readEvidence(_ fips: String) async {
        let windowed = window != .all && window.isServerEligible && activityAvailable != false
        // Activity rides along even for All time: it carries the last-24h signal. It never blocks coloring there.
        async let activity: Void = readActivity(fips)
        if !windowed && countsAvailable != false {
            await readCounts(fips)
        }
        _ = await activity
        let needsRecords: Bool
        if rowCounties.contains(fips) { needsRecords = true }
        else if !allowRawFallback { needsRecords = false }
        else if window != .all {
            // A window is answered by map_zip_activity; raw reads only when it could not answer.
            needsRecords = !windowed || partitions[fips]?.activityKey != window.cacheKey || partitions[fips]?.activityRows == nil
        } else {
            needsRecords = countsAvailable == false || (partitions[fips]?.countRows == nil && partitions[fips]?.countsLoading != true)
        }
        if needsRecords { await readRecords(fips) }
    }

    private func readActivity(_ fips: String) async {
        guard activityAvailable != false else { return }
        let key = window.cacheKey; let current = window
        if partitions[fips]?.activityRows != nil, partitions[fips]?.activityKey == key { return }
        if let cached = await ZIPMapReadCache.shared.getActivity(fips, key: key) {
            change(fips, reproject: true) { $0.activityRows = cached; $0.activityKey = key }
            return
        }
        let start = Date()
        do {
            let rows = try await ZIPLocationReader.fetchActivity(fips: fips, window: current)
            try Task.checkCancellation()
            activityAvailable = true
            await ZIPMapReadCache.shared.putActivity(fips, key: key, rows)
            change(fips, reproject: true) { $0.activityRows = rows; $0.activityKey = key }
            NSLog("NukeCapture county %@: %d activity rows, %.3f seconds", fips, rows.count, Date().timeIntervalSince(start))
        } catch {
            if !Task.isCancelled, ZIPCountFold.isMissingFunction(error) {
                activityAvailable = false
                NSLog("NukeCapture map_zip_activity unavailable; windows use raw observation reads")
            }
        }
    }

    private func readCounts(_ fips: String) async {
        guard partitions[fips]?.countRows == nil, partitions[fips]?.countsLoading != true else { return }
        change(fips) { $0.countsLoading = true }
        defer { change(fips) { $0.countsLoading = false } }
        let start = Date()
        if let cached = await ZIPMapReadCache.shared.getCounts(fips) {
            guard !Task.isCancelled else { return }
            change(fips, reproject: true) { $0.countRows = cached }
            return
        }
        do {
            let rows = try await ZIPLocationReader.fetchCounts(fips: fips)
            try Task.checkCancellation()
            countsAvailable = true
            await ZIPMapReadCache.shared.putCounts(fips, rows)
            change(fips, reproject: true) { $0.countRows = rows }
            NSLog("NukeCapture county %@: %d ZIP count rows, %.3f seconds", fips, rows.count, Date().timeIntervalSince(start))
        } catch {
            if !Task.isCancelled, ZIPCountFold.isMissingFunction(error) {
                countsAvailable = false
                NSLog("NukeCapture map_zip_counts unavailable; falling back to raw observation reads")
            }
        }
    }

    private func readRecords(_ fips: String) async {
        guard partitions[fips]?.complete != true, partitions[fips]?.loading != true else { return }
        change(fips) { $0.loading = true; $0.failed = false }
        defer { change(fips) { $0.loading = false; $0.clockLoading = false } }
        do {
            if partitions[fips]?.cursor == nil, let cached = await ZIPMapReadCache.shared.get(fips) {
                try Task.checkCancellation()
                change(fips, reproject: true) { $0.rows = cached; $0.complete = true }
                NSLog("NukeCapture county %@: reused %d cached observations", fips, cached.count)
                return
            }
            let start = Date()
            try await CountyEvidenceBatch.readAll(after: partitions[fips]?.cursor, fetch: { after, size in
                try await ZIPLocationReader.fetch(fips: fips, after: after, size: size)
            }, publish: { batch in
                try Task.checkCancellation()
                self.change(fips, reproject: !batch.rows.isEmpty) { $0.rows.append(contentsOf: batch.rows); $0.cursor = batch.cursor }
                NSLog("NukeCapture county %@: %d observations, page tail=%d, read=%.3f seconds", fips,
                      self.partitions[fips]?.rows.count ?? 0, batch.complete ? 1 : 0, Date().timeIntervalSince(start))
            })
            change(fips) { $0.clockLoading = true }
            let rows = partitions[fips]?.rows ?? []
            let parents = try await ZIPLocationReader.readClocks(rows: rows)
            try Task.checkCancellation()
            let enriched = await Task.detached(priority: .userInitiated) {
                rows.map { original -> CountyLocationRow in
                    var row = original; row.auctionClock = AuctionLocationClock.resolve(row, parent: parents[row.vehicles.id]); return row
                }
            }.value
            try Task.checkCancellation()
            change(fips, reproject: true) { $0.rows = enriched; $0.complete = true }
            await ZIPMapReadCache.shared.put(fips, enriched)
            NSLog("NukeCapture county %@: complete %d observations with source clocks, %.3f seconds", fips,
                  enriched.count, Date().timeIntervalSince(start))
        } catch {
            if !Task.isCancelled { change(fips) { $0.failed = true } }
        }
    }

    private func readGeometry(_ fips: String) async {
        guard partitions[fips]?.geometryComplete != true, partitions[fips]?.geometryLoading != true else { return }
        change(fips) { $0.geometryLoading = true; $0.geometryFailed = false }
        defer { change(fips) { $0.geometryLoading = false } }
        do {
            let cached = await ZIPMapReadCache.shared.getGeometry(fips)
            let boundary: CountyZIPGeometry
            if let cached { boundary = cached.0 }
            else { boundary = try await Task.detached(priority: .userInitiated) { try CountyZIPGeometry.county(fips) }.value }
            let result: (overlays: [MKOverlay], labels: [ZIPAreaLabel])
            if let cached { result = (cached.1, cached.2) }
            else {
                result = try await boundary.areas(fips: fips)
                await ZIPMapReadCache.shared.putGeometry(fips, boundary, result.overlays, result.labels)
            }
            try Task.checkCancellation()
            change(fips, reproject: true) { $0.areas = result.overlays; $0.labels = result.labels; $0.geometryComplete = true }
            NSLog("NukeCapture county %@: %d ZIP shapes loaded", fips, result.overlays.count)
        } catch {
            if !Task.isCancelled { change(fips) { $0.geometryFailed = true } }
        }
    }
}

private struct MapAreaPresentation<Report: View>: ViewModifier {
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Binding var isPresented: Bool
    @ViewBuilder let report: () -> Report

    func body(content: Content) -> some View {
        if horizontalSizeClass == .regular {
            content.inspector(isPresented: $isPresented, content: report)
        } else {
            // The compact sheet hosts navigation and its Done action at either detent.
            content.sheet(isPresented: $isPresented, content: report)
        }
    }
}

struct CountyZIPDrill: View {
    @State private var county: CountySelection?
    @StateObject private var reader = ZIPViewportReader()
    @StateObject private var zipResults = ZIPBrowseResults()
    @EnvironmentObject private var session: SessionStore
    @State private var viewport: ZIPMapViewport?
    @State private var retryRevision = 0
    @State private var observations: [CountyLocationRow] = []
    @Binding var query: String
    @State private var searchIssue: String?
    @State private var showSearchIssue = false
    @State private var areas: [MKOverlay] = []
    @State private var areaLabels: [ZIPAreaLabel] = []
    @Binding var selectedZIP: String?
    let searchingArea: Bool
    let searchAll: () -> Void
    let showListings: (String) -> Void
    @State private var showInfo = false
    @State private var inspectingSearchMap = false
    @State private var showGaps = false
    @State private var showDates = false
    @State private var showReport = false
    @State private var reportPath = NavigationPath()
    @State private var reportDetent = PresentationDetent.medium
    @State private var fittedDetent = PresentationDetent.medium
    @State private var returnDetent: PresentationDetent?
    @State private var followsContent = true
    @State private var showAreaActivity = false
    @State private var showMakePicker = false
    @State private var make: String?
    @State private var period = MapObservationWindow.lastDays(7)
    @State private var live: LiveActivity?
    @State private var pulses: [ZIPPulseAnnotation] = []
    @State private var scale = GeographicScale.state
    @State private var summary = CountyEvidenceSummary(rows: [], fips: "", make: nil, crosswalk: [:])
    @State private var counts: [String: Int] = [:]
    @State private var latest: Date?
    @State private var earliest: Date?
    @State private var focus: MKMapRect?
    @State private var requestedZIP: String?
    @State private var displayedProjection: ProjectionKey?
    @State private var availableMakes: [ZIPActivityFold.Count] = []
    @State private var visibleZIPs = Set<String>()
    @State private var visibleVehicles = 0

    private var readCounties: [String] {
        var keys = viewport?.counties ?? []
        for fips in viewport?.selectedCounties ?? [] where !keys.contains(fips) { keys.append(fips) }
        // Searches can seed a distant partition before the camera arrives.
        if let county, (viewport == nil || requestedZIP != nil), !keys.contains(county.fips) { keys.insert(county.fips, at: 0) }
        if let zip = selectedZIP, let fips = CountyEvidenceSummary.zipCounties[zip], !keys.contains(fips) { keys.append(fips) }
        return keys
    }
    /// Counties whose raw observations (and auction clocks) are needed: only the selected ZIP's,
    /// unless a date window is applied or the counts RPC is not deployed.
    private var windowFast: Bool { period != .all && period.isServerEligible && reader.activityAvailable != false }
    private var rowCounties: Set<String> {
        if showReport {
            guard showAreaActivity, let zip = selectedZIP else { return [] }
            return Set(selectedCounties(for: zip))
        }
        if hasAreaSearch && !inspectingSearchMap { return [] }
        if showGaps || (period == .all && reader.countsAvailable == false) || (period != .all && !windowFast) {
            return Set(readCounties)
        }
        return []
    }
    private var readKey: String { readCounties.sorted().joined(separator: ",") + "|" + rowCounties.sorted().joined(separator: ",") }
    private func colorReady(_ fips: String) -> Bool {
        guard let partition = reader.partitions[fips] else { return false }
        if partition.complete { return true }
        if period == .all { return partition.countRows != nil }
        return windowFast && partition.activityRows != nil && partition.activityKey == period.cacheKey
    }
    private var loading: Bool { readCounties.contains { !colorReady($0) } }
    private var clockLoading: Bool { readCounties.contains { reader.partitions[$0]?.clockLoading == true } }
    private var failed: Bool { readCounties.contains { reader.partitions[$0]?.failed == true } }
    private var geometryLoading: Bool { readCounties.contains { reader.partitions[$0]?.geometryComplete != true && reader.partitions[$0]?.geometryFailed != true } }
    private var geometryFailed: Bool { readCounties.contains { reader.partitions[$0]?.geometryFailed == true } }
    private var allRowsProjected: Bool { projectionKey.rowsComplete && displayedProjection == projectionKey }
    private var projectionKey: ProjectionKey {
        ProjectionKey(partitions: readKey, revision: reader.revision, make: make, window: period,
                      viewport: ViewportSnap(viewport?.bounds), totalsReady: !loading && !geometryLoading && !geometryFailed,
                      rowsComplete: !readCounties.isEmpty && readCounties.allSatisfy { reader.partitions[$0]?.complete == true })
    }
    private var hasAreaTotal: Bool {
        !readCounties.isEmpty && !loading && !geometryLoading && !geometryFailed && displayedProjection == projectionKey
    }


    private var coverageGaps: [CountyZIPGroup] {
        guard displayedProjection?.window == period, displayedProjection?.make == make else { return [] }
        return summary.groups.filter { group in
            !group.isZIP || (!geometryLoading && !geometryFailed && !areas.contains { ($0 as? MKShape)?.title == group.id })
        }
    }

    private func selectedCounties(for zip: String) -> [String] {
        readCounties.filter { fips in
            reader.partitions[fips]?.areas.contains { ($0 as? MKShape)?.title == zip } == true || CountyEvidenceSummary.zipCounties[zip] == fips
        }
    }

    private var browseScope: ZIPBrowsePage.Scope? {
        guard let zip = selectedZIP else { return nil }
        return .init(zip: zip, counties: selectedCounties(for: zip).sorted(), make: make, window: period, viewer: session.viewerId)
    }

    private func selectedZIPComplete(_ zip: String) -> Bool {
        guard !geometryLoading, !geometryFailed else { return false }
        let members = selectedCounties(for: zip)
        return !members.isEmpty && members.allSatisfy { reader.partitions[$0]?.complete == true }
    }

    /// Metros with the most recorded vehicles (market_pulse metro dimension), used as
    /// one-tap entry points when the map is zoomed out too far to read any county.
    static let quickMetros: [(name: String, lat: Double, lon: Double)] = [
        ("Los Angeles", 34.05, -118.25), ("Scottsdale", 33.49, -111.93),
        ("Houston", 29.76, -95.37), ("Dallas", 32.78, -96.80),
        ("South Florida", 26.40, -80.15), ("Indianapolis", 39.77, -86.16),
    ]
    static func rect(lat: Double, lon: Double, span: Double = 1.2) -> MKMapRect {
        let a = MKMapPoint(CLLocationCoordinate2D(latitude: lat + span / 2, longitude: lon - span / 2))
        let b = MKMapPoint(CLLocationCoordinate2D(latitude: lat - span / 2, longitude: lon + span / 2))
        return MKMapRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y))
    }

    init(query: Binding<String>, selectedZIP: Binding<String?>, searchingArea: Bool, searchAll: @escaping () -> Void,
         showListings: @escaping (String) -> Void) {
        _selectedZIP = selectedZIP
        self.searchingArea = searchingArea
        self.searchAll = searchAll
        self.showListings = showListings
        _query = query
        #if DEBUG
        if let fips = ProcessInfo.processInfo.environment["NUKE_DEBUG_COUNTY"] {
            _county = State(initialValue: CountySelection(fips: fips))
        }
        #endif
    }

    private var hasAreaSearch: Bool {
        searchingArea && selectedZIP != nil && RecordedZIPSearch.isVehicleTerm(query)
    }

    var body: some View {
        let showingResults = hasAreaSearch && !inspectingSearchMap
        let browseRequest = zipResults.request(for: browseScope)
        ZStack(alignment: .topLeading) {
            mapCanvas
                .ignoresSafeArea(.container, edges: [.top, .bottom])
                .accessibilityHidden(showingResults)
                .allowsHitTesting(!showingResults)
            if hasAreaSearch, let zip = selectedZIP {
                RecordedZIPSearch(zip: zip, counties: selectedCounties(for: zip).sorted(), term: query, make: make,
                                  window: period, showAllDates: { period = .all },
                                  showMap: { inspectingSearchMap = true }, searchAll: searchAll)
                    .background(Color(.systemGroupedBackground))
                    .opacity(showingResults ? 1 : 0)
                    .accessibilityHidden(!showingResults)
                    .allowsHitTesting(showingResults)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .toolbar {
            if !showingResults && searchingArea {
                ToolbarItem(placement: .topBarTrailing) { mapTools }
                if let zip = selectedZIP {
                    ToolbarItem(placement: .principal) {
                        Button { openReport() } label: {
                            VStack(spacing: 0) {
                                HStack(spacing: 4) {
                                    Text("ZIP \(zip)")
                                    Image(systemName: "chevron.down")
                                        .font(.caption2.weight(.semibold))
                                        .accessibilityHidden(true)
                                }
                                .font(.subheadline.weight(.semibold))
                                Text(zipCount).font(.caption)
                            }
                            .monospacedDigit()
                            .frame(minHeight: 44)
                            .contentShape(.rect)
                        }
                        .accessibilityLabel([scopeTitle, scopeSubtitle].joined(separator: ", "))
                        .accessibilityHint("Shows matching vehicles and area activity")
                        .accessibilityIdentifier("explore.map.scope")
                    }
                }
            }
        }
        .safeAreaInset(edge: .bottom, alignment: .trailing, spacing: 0) {
            if hasAreaSearch && inspectingSearchMap {
                Button("Search results", systemImage: "list.bullet") { inspectingSearchMap = false }
                    .buttonStyle(.glass)
                    .controlSize(.large)
                    .padding(.trailing)
                    .padding(.bottom, 8)
            }
        }
        .onSubmit(of: .search) {
            if searchingArea {
                searchZIP()
                showSearchIssue = searchIssue != nil
            }
        }
        .alert("ZIP unavailable", isPresented: $showSearchIssue) {
            Button("OK") {}
        } message: {
            Text(searchIssue ?? "")
        }
        .onChange(of: searchingArea) { _, scoped in
            if scoped && CountyLocationRow.zip(query) != nil { searchZIP() }
        }
        .onChange(of: query) { _, value in
            inspectingSearchMap = false
            if searchingArea, CountyLocationRow.zip(value) != nil { searchZIP() }
        }
        .onChange(of: hasAreaSearch) { _, active in
            if !active { inspectingSearchMap = false }
        }
        .sheet(isPresented: $showMakePicker) { MakePickerSheet(selected: $make, makes: availableMakes) }
        .sheet(isPresented: $showDates) { MapDateWindowPicker(window: $period, earliest: allRowsProjected ? earliest : nil, latest: allRowsProjected ? latest : nil,
                                                     undatedRecords: allRowsProjected ? observations.filter { $0.auctionClock.date == nil }.count : nil) }
        .modifier(MapAreaPresentation(isPresented: $showReport) { areaReport })
        .onChange(of: showReport) { _, open in if !open { showAreaActivity = false } }
        .sheet(isPresented: $showInfo) {
            NavigationStack {
                List {
                    if hasAreaTotal {
                        Text("\(NukeDisplay.count(visibleVehicles, "ZIP match", "ZIP matches")) across the visible ZIP areas for these filters. A vehicle can contribute to more than one area or reporting county.")
                    }
                    if allRowsProjected, let latest { Text("Latest matched auction close: \(AuctionLocationClock.label(latest)) · UTC.") }
                    Text("Records without a matched auction date appear under All time.")
                    if hasAreaTotal, let live, live.fresh > 0 {
                        Text("\(live.sold) sold · \(live.listed) newly listed in 24h")
                    }
                    mapLegend
                    Text("Color shows distinct vehicles with source ZIP evidence in fixed bands: 1–4, 5–19, 20–99 and 100 or more. Unshaded areas have no matching mapped evidence in this loaded region; that does not establish an inactive market. These are not completed sales, current availability or bid counts. The date window uses the matching source auction's close date, as a UTC calendar day. End dates do not establish a completed sale. Conflicting or absent dates remain undated; intake dates never substitute for auction dates.")
                Text("\(viewport?.counties.count ?? 0) counties intersect this screen. Captured ZIP history is read across their borders. This is not a census of every vehicle or every auction.")
                Text("Completed region reads are reused for up to 10 minutes during this map session. Auction event dates and location intake dates are separate. This is a current read of recorded evidence, not an immutable historical snapshot.")
                    Text("ZIP areas are Census 2020 ZIP Code Tabulation Areas. Some postal ZIPs have no area, and ZIPs can cross county boundaries. County conflicts and missing source ZIPs remain available under Coverage.")
                    Text("Pulsing dots mark ZIPs with an auction that closed as sold in the last 24 hours, or a live auction Nuke first captured in the last 24 hours (that is when we saw it, not necessarily when the seller posted it). The dot sits at the ZIP's center, not at a car.")
                    Text("A location record can place a vehicle in an area at the time of a listing or photo. It does not establish its exact or current location.")
                    Link("Census ZIP area definitions", destination: URL(string: "https://www.census.gov/programs-surveys/geography/guidance/geo-areas/zctas.html")!)
                }
                .navigationTitle("Sources and coverage").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showInfo = false } } }
            }
        }
        .sheet(isPresented: $showGaps) {
            NavigationStack {
                List {
                    Text("These vehicles have missing, conflicting or unmapped source ZIP evidence. Groups may overlap.")
                        .font(.footnote).foregroundStyle(.secondary)
                    if failed || geometryFailed {
                        Text("Some location evidence couldn’t load.")
                        Button("Retry") { retryRevision += 1 }
                    } else if !allRowsProjected || geometryLoading {
                        ProgressView("Reading location evidence…")
                    } else if coverageGaps.isEmpty {
                        Text("No gaps found in this map area for these filters.")
                    }
                    ForEach(coverageGaps) { group in
                        NavigationLink { CountyZIPVehicles(group: group) } label: {
                            LabeledContent(group.label, value: "\(group.vehicles.count.formatted()) vehicles")
                        }
                    }
                }
                .navigationTitle("Location coverage").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showGaps = false } } }
            }
        }
        .task {
            if searchingArea, CountyLocationRow.zip(query) != nil { searchZIP() }
            #if DEBUG
            if focus == nil, let fips = ProcessInfo.processInfo.environment["NUKE_DEBUG_COUNTY"],
               let boundary = try? await Task.detached(priority: .userInitiated, operation: { try CountyZIPGeometry.county(fips) }).value {
                focus = boundary.bounds
            }
            #endif
        }
        .task(id: "\(readKey):\(retryRevision):\(period.cacheKey):\(showReport)") {
            do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
            await reader.read(readCounties, rows: rowCounties, window: period, allowRawFallback: !showReport)
            #if DEBUG
            if !Task.isCancelled, ProcessInfo.processInfo.environment["NUKE_DEBUG_MAP_REPORT"] == "1" {
                await project()
                if selectedZIP != nil, !showReport { openReport() }
            }
            #endif
        }
        .task(id: browseRequest) { await zipResults.read(browseRequest) }
        .task(id: projectionKey) {
            do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
            await project()
        }
    }

    @ViewBuilder private var areaReport: some View {
        if let scope = browseScope {
            let zip = scope.zip
            NavigationStack(path: $reportPath) {
                ZIPAreaVehicles(scope: scope, results: zipResults,
                                make: $make, window: $period, makes: availableMakes,
                                showActivity: { showAreaActivity = true }, fit: fitReport)
                    .navigationTitle("ZIP \(zip)")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { showReport = false }
                        }
                    }
                    .navigationDestination(for: VehicleHeaderRow.self) { vehicle in
                        VehicleDetailView(vehicleId: vehicle.id.uuidString.lowercased(), embedInNavigationStack: false)
                            .environment(\.vehicleListingContext, true)
                    }
                    .navigationDestination(isPresented: $showAreaActivity) { areaActivity(zip) }
            }
            .onChange(of: reportPath.isEmpty && !showAreaActivity) { _, atRoot in
                if atRoot {
                    if let returnDetent { reportDetent = returnDetent }
                    returnDetent = nil
                } else {
                    returnDetent = reportDetent
                    reportDetent = .large
                }
            }
            .presentationDetents([fittedDetent, .large], selection: Binding(get: { reportDetent }, set: { selected in
                guard selected != reportDetent else { return }
                followsContent = false
                returnDetent = nil
                reportDetent = selected
            }))
            .presentationDragIndicator(.automatic)
        }
    }

    private func openReport() {
        reportPath = NavigationPath()
        fittedDetent = .medium
        reportDetent = .medium
        followsContent = true
        returnDetent = nil
        showReport = true
    }

    private func fitReport(_ height: CGFloat?) {
        guard followsContent, reportPath.isEmpty, !showAreaActivity, showReport else { return }
        if let height {
            // SwiftUI's fixed detent adds the bottom safe area. The navigation
            // bar and drag indicator sit above the measured scroll content.
            fittedDetent = .height(ceil(height) + 64)
            reportDetent = fittedDetent
        } else {
            reportDetent = .large
        }
    }

    @ViewBuilder private func areaActivity(_ zip: String) -> some View {
        if displayedProjection?.window == period, displayedProjection?.make == make,
           let group = summary.groups.first(where: { $0.id == zip }) {
            ZIPActivityView(group: group, window: period, complete: selectedZIPComplete(zip), selectedMake: make,
                            outline: areas.filter { ($0 as? MKShape)?.title == zip })
        } else {
            List {
                if failed || geometryFailed {
                    Text("Couldn’t finish reading area activity.")
                    Button("Try again") { retryRevision += 1 }
                } else if selectedZIPComplete(zip) && displayedProjection == projectionKey {
                    Text("No matching location evidence for these filters.")
                } else {
                    ProgressView("Reading area activity…")
                }
            }
            .navigationTitle("Area activity").navigationBarTitleDisplayMode(.inline)
        }
    }

    private var mapCanvas: some View {
        CountyChoropleth(counts: scale.needsPreciseEvidence ? [:] : counts,
                         geometry: areas, focus: focus, highlighted: selectedZIP,
                         areaLabels: scale.needsPreciseEvidence ? [] : areaLabels,
                         pulses: scale.needsPreciseEvidence ? [] : pulses,
                         drawsAreas: !scale.needsPreciseEvidence,
                         onScaleChange: { if scale != $0 { scale = $0 } },
                         onViewportChange: { viewport = $0 },
                         onCountyFocus: { fips in selectCounty(fips) }) {
            requestedZIP = nil
            selectedZIP = $0
        }
    }

    private var mapTools: some View {
        Menu {
            if let searchIssue { Text(searchIssue) }
            if failed || geometryFailed {
                Button("Try again", systemImage: "arrow.clockwise") { retryRevision += 1 }
            }
            if selectedZIP == nil { Text(scopeTitle) }
            Section("Filter map") {
                Button { showMakePicker = true } label: { Label(make ?? "All makes", systemImage: "car") }
                Button { showDates = true } label: { Label(period == .all ? "All time" : period.displayLabel, systemImage: "calendar") }
            }
            Section {
                Button { showInfo = true } label: { Label("Legend and sources", systemImage: "map") }
                Button { showGaps = true } label: { Label("Location coverage", systemImage: "info.circle") }
            }
            if let zip = selectedZIP {
                Button("Seller listings in ZIP \(zip)", systemImage: "car.2") { showListings(zip) }
                Button("Clear ZIP \(zip)", systemImage: "xmark") {
                    requestedZIP = nil
                    selectedZIP = nil
                    if CountyLocationRow.zip(query) != nil { query = "" }
                }
            }
            if readCounties.isEmpty && selectedZIP == nil {
                Menu("Go to a metro", systemImage: "location") {
                    ForEach(Self.quickMetros, id: \.name) { metro in
                        Button(metro.name) { focus = Self.rect(lat: metro.lat, lon: metro.lon) }
                    }
                }
            }
        } label: {
            Label("Map filters and legend", systemImage: "slider.horizontal.3")
        }
        .menuIndicator(.hidden)
        .accessibilityLabel("Map filters and legend")
        .accessibilityValue([make ?? "All makes", period.displayLabel].joined(separator: ", "))
        .accessibilityIdentifier("explore.map.filters")
    }

    private var zipCount: String { zipResults.countLabel(for: browseScope) }

    private var scopeTitle: String {
        if let zip = selectedZIP { return "ZIP \(zip) · \(zipCount)" }
        if scale.needsPreciseEvidence { return "\(scale.rawValue) · current presence unknown" }
        if readCounties.isEmpty { return "Select a ZIP on the map" }
        if hasAreaTotal { return "\(NukeDisplay.count(visibleVehicles, "ZIP match", "ZIP matches")) in view" }
        return failed || geometryFailed ? "Area total unavailable" : "Reading map evidence…"
    }

    private var scopeSubtitle: String {
        let dates = period == .all ? "All recorded dates" : "Auction closes · " + period.displayLabel + " · UTC"
        let fields = [make, dates].compactMap { $0 }
        return fields.joined(separator: " · ")
    }

    private var mapLegend: some View {
        VStack(alignment: .leading) {
            Text("Vehicles by reported ZIP").font(.subheadline.weight(.semibold))
            HStack(spacing: 10) {
                ForEach(Array(ZIPMapPalette.labels.enumerated()), id: \.offset) { bin, title in
                    Label {
                        Text(title).monospacedDigit()
                    } icon: {
                        RoundedRectangle(cornerRadius: 2).fill(Color(uiColor: ZIPMapPalette.color(bin: bin)))
                            .frame(width: 12, height: 12)
                    }
                }
            }.font(.caption)
        }
    }

    private struct ProjectionKey: Hashable {
        let partitions: String; let revision: Int; let make: String?; let window: MapObservationWindow
        /// Coarse on purpose: a small pan keeps the same key and does not re-run the fold.
        let viewport: ViewportSnap?
        let totalsReady: Bool
        let rowsComplete: Bool
    }

    // Geometry and labels have immutable coordinates/titles before publication;
    // this snapshot contains no map view, renderer or mutable UI state.
    private struct Projection: @unchecked Sendable {
        let summary: CountyEvidenceSummary
        let counts: [String: Int]
        let visibleVehicles: Int
        let makes: [ZIPActivityFold.Count]
        let rows: [CountyLocationRow]
        let areas: [MKOverlay]
        let labels: [ZIPAreaLabel]
        let visible: Set<String>
        let live: LiveActivity?
        let pulses: [ZIPPulseAnnotation]
        let dateLimits: ClosedRange<Date>?
    }

    private func selectCounty(_ fips: String) {
        guard county?.fips != fips else { return }
        county = CountySelection(fips: fips)
    }

    private func searchZIP() {
        guard let zip = CountyLocationRow.zip(query) else { searchIssue = nil; return }
        guard let fips = CountyEvidenceSummary.zipCounties[zip] else {
            searchIssue = "No geographic crosswalk recorded for ZIP \(zip)"; return
        }
        searchIssue = nil
        selectedZIP = zip
        requestedZIP = zip; selectCounty(fips)
        if let area = areas.first(where: { ($0 as? MKShape)?.title == zip }) {
            focus = area.boundingMapRect; selectedZIP = zip; requestedZIP = nil
        }
    }

    private func project() async {
        let keys = readCounties; let partitions = reader.partitions; let bounds = viewport?.bounds
        let selectedMake = make; let window = period; let key = projectionKey
        let windowKey = window.cacheKey
        let task = Task.detached(priority: .userInitiated) {
            let start = Date()
            var seenRows = Set<UUID>(); var seenZIPs = Set<String>()
            var rows: [CountyLocationRow] = []; var shapes: [MKOverlay] = []; var labels: [ZIPAreaLabel] = []
            var membership: [String: Set<String>] = [:]; var visible = Set<String>()
            var countRows: [ZIPCountRow] = []; var summaryRows: [CountyLocationRow] = []
            var activityRows: [ZIPActivityRow] = []; var activityKnown = !keys.isEmpty
            for key in keys.sorted() {
                guard let partition = partitions[key] else { continue }
                let fresh = partition.rows.filter { seenRows.insert($0.id).inserted }
                rows.append(contentsOf: fresh)
                // Color from the server's per-ZIP counts unless this county's raw rows are complete
                // (or a date window needs them); raw rows still back the drill-down summary.
                if let counts = partition.countRows, window == .all, !partition.complete {
                    countRows.append(contentsOf: counts)
                } else if window != .all, window.isServerEligible, !partition.complete,
                          partition.activityKey == windowKey, let activity = partition.activityRows {
                    // The window is answered by map_zip_activity (auction close dates, UTC days).
                    countRows.append(contentsOf: activity.filter { $0.windowed > 0 }.map(\.countRow))
                } else { summaryRows.append(contentsOf: fresh) }
                if let activity = partition.activityRows { activityRows.append(contentsOf: activity) } else { activityKnown = false }
                let zips = Set(partition.areas.compactMap { ($0 as? MKShape)?.title })
                if partition.geometryComplete { membership[key] = zips }
                let newZIPs = zips.subtracting(seenZIPs)
                shapes.append(contentsOf: partition.areas.filter { newZIPs.contains(($0 as? MKShape)?.title ?? "") })
                labels.append(contentsOf: partition.labels.filter { newZIPs.contains($0.zip) })
                seenZIPs.formUnion(zips)
            }
            for shape in shapes where bounds == nil || CountyChoropleth.Coordinator.intersects(shape, bounds!) {
                if let zip = (shape as? MKShape)?.title { visible.insert(zip) }
            }
            let filtered = summaryRows.filter { window.includes($0) }
            let result = CountyEvidenceSummary(rows: filtered, fips: "", make: selectedMake,
                                               crosswalk: CountyEvidenceSummary.zipCounties, countyZIPs: membership)
            var counts = ZIPCountFold.counts(countRows, make: selectedMake, crosswalk: CountyEvidenceSummary.zipCounties,
                                             countyZIPs: membership)
            for group in result.groups where group.isZIP { counts[group.id, default: 0] += group.vehicles.count }
            let visibleMatches = counts.filter { visible.contains($0.key) }.values.reduce(0, +)
            var makes = ZIPActivityFold.makeCounts(filtered.filter { visible.contains(CountyLocationRow.zip($0.postal_code) ?? "") })
            if !countRows.isEmpty {
                var merged = Dictionary(uniqueKeysWithValues: makes.map { ($0.id, $0) })
                for count in ZIPCountFold.makeCounts(countRows, visible: visible) {
                    let prior = merged[count.id]
                    merged[count.id] = ZIPActivityFold.Count(id: count.id, label: prior?.label ?? count.label, count: (prior?.count ?? 0) + count.count)
                }
                makes = merged.values.sorted { $0.count == $1.count ? $0.id < $1.id : $0.count > $1.count }
            }
            // Last-24h signal for the ZIPs on screen. Unknown (nil) until every county in view has answered.
            var liveResult: LiveActivity?; var pulseDots: [ZIPPulseAnnotation] = []
            if activityKnown {
                let fold = LiveActivityFold.fold(activityRows, make: selectedMake, crosswalk: CountyEvidenceSummary.zipCounties,
                                                 countyZIPs: membership, visible: visible)
                liveResult = fold.total
                var centers: [String: CLLocationCoordinate2D] = [:]
                for label in labels where centers[label.zip] == nil { centers[label.zip] = label.coordinate }
                pulseDots = fold.byZIP.sorted { $0.value.fresh == $1.value.fresh ? $0.key < $1.key : $0.value.fresh > $1.value.fresh }
                    .prefix(40).compactMap { zip, activity in
                        centers[zip].map { ZIPPulseAnnotation(zip: zip, coordinate: $0, fresh: activity.fresh, sold: activity.sold, listed: activity.listed) }
                    }
            }
            NSLog("NukeCapture viewport fold: %d counties, %d records, %d count rows, %.3f seconds", keys.count, rows.count, countRows.count, Date().timeIntervalSince(start))
            let dates = rows.compactMap { $0.auctionClock.date }
            let limits = dates.min().flatMap { first in dates.max().map { first...$0 } }
            return Projection(summary: result, counts: counts, visibleVehicles: visibleMatches, makes: makes, rows: rows,
                              areas: shapes, labels: labels, visible: visible, live: liveResult, pulses: pulseDots, dateLimits: limits)
        }
        let result = await withTaskCancellationHandler(operation: { await task.value }, onCancel: { task.cancel() })
        guard !Task.isCancelled else { return }
        summary = result.summary; availableMakes = result.makes; observations = result.rows
        areas = result.areas; areaLabels = result.labels; visibleZIPs = result.visible
        live = result.live; pulses = result.pulses
        counts = result.counts; visibleVehicles = result.visibleVehicles
        if let limits = result.dateLimits {
            earliest = limits.lowerBound; latest = limits.upperBound
        } else {
            earliest = nil; latest = nil
        }
        if let zip = requestedZIP, let area = areas.first(where: { ($0 as? MKShape)?.title == zip }) {
            focus = area.boundingMapRect; selectedZIP = zip; requestedZIP = nil
        }
        #if DEBUG
        if let zip = ProcessInfo.processInfo.environment["NUKE_DEBUG_ZIP"],
           areas.contains(where: { ($0 as? MKShape)?.title == zip }) { selectedZIP = zip }
        #endif
        displayedProjection = key
    }
}

struct MapDateWindowPicker: View {
    enum Clock { case auctionClose, sellerPosted }
    let clock: Clock
    @Binding var window: MapObservationWindow
    let earliest: Date?
    let latest: Date?
    let undatedRecords: Int?
    @Environment(\.dismiss) private var dismiss
    @State private var start: Date
    @State private var end: Date
    @State private var editing: Bound?

    private enum Bound: String { case from = "From", through = "Through" }

    init(window: Binding<MapObservationWindow>, earliest: Date?, latest: Date?, undatedRecords: Int?, clock: Clock = .auctionClose) {
        self.clock = clock
        _window = window
        self.earliest = earliest
        self.latest = latest
        self.undatedRecords = undatedRecords
        let current = window.wrappedValue
        let now = Date()
        let calendar = AuctionLocationClock.calendar
        _start = State(initialValue: calendar.startOfDay(for: current.start ?? earliest ?? now))
        _end = State(initialValue: calendar.startOfDay(for: current.end?.addingTimeInterval(-1) ?? latest ?? now))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Button("Last 7 days") { window = .lastDays(7); dismiss() }
                    Button("Last 30 days") { window = .lastDays(30); dismiss() }
                    Button("All time") { window = .all; dismiss() }
                    dateRow(.from, date: start)
                    dateRow(.through, date: end)
                    if let editing {
                        Group {
                            switch editing {
                            case .from: DatePicker("From", selection: $start, displayedComponents: .date)
                            case .through: DatePicker("Through", selection: $end, in: start..., displayedComponents: .date)
                            }
                        }
                        .datePickerStyle(.graphical)
                        .labelsHidden()
                    }
                    Button("Apply date range") {
                        let calendar = AuctionLocationClock.calendar
                        window = MapObservationWindow(start: calendar.startOfDay(for: start),
                                                      end: calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: max(start, end))))
                        dismiss()
                    }.disabled(end < start)
                } header: { Text("Any time interval") }
                if clock == .auctionClose, let earliest, let latest {
                    Section("Matched auction close dates · UTC") {
                        Text("\(AuctionLocationClock.label(earliest)) – \(AuctionLocationClock.label(latest))")
                        Text("Filters the close date of the auction matched to each location source. A close does not establish a sale.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                Section {
                    Text(clock == .sellerPosted ? "Dates follow the seller’s posting date in UTC. All time includes listings without a recorded posting date."
                         : undatedRecords.map { "\($0.formatted()) location records have no matched auction close date. All time includes them." }
                           ?? "All time includes vehicles without a matched auction close date.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .environment(\.timeZone, AuctionLocationClock.calendar.timeZone)
            .environment(\.calendar, AuctionLocationClock.calendar)
            .navigationTitle(clock == .sellerPosted ? "Seller posting dates" : "Auction dates").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .onChange(of: start) { _, value in if end < value { end = value } }
        }
    }

    private func dateRow(_ bound: Bound, date: Date) -> some View {
        let displayedDate = AuctionLocationClock.label(date)
        return Button {
            editing = editing == bound ? nil : bound
        } label: {
            HStack {
                Text(bound.rawValue).foregroundStyle(.primary)
                Spacer()
                Text(displayedDate)
                Image(systemName: editing == bound ? "chevron.up" : "chevron.down")
                    .font(.caption.weight(.semibold))
            }
        }
        .accessibilityLabel(bound.rawValue)
        .accessibilityValue(displayedDate)
        .accessibilityHint(editing == bound ? "Closes the calendar" : "Opens the calendar")
        .accessibilityIdentifier("map.dates.\(bound.rawValue.lowercased())")
    }
}

// Listing identity is the source episode, not the vehicle. A vehicle can have
// several auctions in different places. Attribute only an exact source URL join.
struct ZIPListingRow: Decodable, Identifiable {
    let id: UUID
    let vehicle_id: UUID
    let bat_listing_url: String?
    let seller_username: String?
    let seller_external_identity_id: UUID?

    static func sourceKey(_ raw: String?) -> String? {
        guard let raw, let url = URL(string: raw),
              ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
              let host = url.host?.lowercased(), ["bringatrailer.com", "www.bringatrailer.com"].contains(host),
              url.path.hasPrefix("/listing/") else { return nil }
        return "bringatrailer.com/" + url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }
}

struct ZIPBusinessRow: Decodable, Identifiable {
    let id: UUID
    let vehicle_id: UUID
    let relationship_type: String?
    let organizations: Business?
    struct Business: Decodable, Identifiable {
        let id: UUID
        let business_name: String?
        let business_type: String?
        let city: String?
        let state: String?
        let zip_code: String?
        let source_url: String?
    }
    static func publicBusinesses(_ rows: [Self], zip: String) -> [Business] {
        let platformIDs = Set(rows.filter { $0.relationship_type == "auction_platform" }.compactMap { $0.organizations?.id })
        let candidates = rows.compactMap(\.organizations).filter {
            !platformIDs.contains($0.id) && !["auction_platform", "marketplace", "platform"].contains($0.business_type?.lowercased() ?? "")
        }
        return Dictionary(grouping: candidates, by: \.id).values.compactMap(\.first).sorted {
            let a = CountyLocationRow.zip($0.zip_code) == zip; let b = CountyLocationRow.zip($1.zip_code) == zip
            return a != b ? a : ($0.business_name ?? "") < ($1.business_name ?? "")
        }
    }
}

struct ZIPActivityFold {
    struct Count: Identifiable {
        let id: String
        let label: String
        let count: Int
    }
    struct Seller: Identifiable {
        let id: String
        let name: String
        let listings: [ZIPListingRow]
    }
    let makes: [Count]
    let sources: [Count]
    let sellers: [Seller]
    let linkedVehicleCount: Int
    let listingCount: Int
    let ambiguousSellerCount: Int

    static func makeCounts(_ rows: [CountyLocationRow]) -> [Count] {
        var vehicles: [String: Set<UUID>] = [:]; var names: [String: String] = [:]
        for row in rows {
            guard let make = row.vehicles.make?.trimmingCharacters(in: .whitespacesAndNewlines), !make.isEmpty else { continue }
            let key = make.lowercased()
            vehicles[key, default: []].insert(row.vehicles.id)
            if names[key] == nil { names[key] = make }
        }
        return vehicles.map { Count(id: $0.key, label: names[$0.key]!, count: $0.value.count) }
            .sorted { $0.count == $1.count ? $0.id < $1.id : $0.count > $1.count }
    }

    init(group: CountyZIPGroup, listings: [ZIPListingRow]) {
        var makeVehicles: [String: Set<UUID>] = [:]
        var sourceVehicles: [String: Set<UUID>] = [:]
        var sourceKeys: [UUID: Set<String>] = [:]
        for vehicle in group.vehicles {
            let make = vehicle.vehicle.make?.trimmingCharacters(in: .whitespacesAndNewlines)
            makeVehicles[make?.isEmpty == false ? make! : "Make unrecorded", default: []].insert(vehicle.id)
            for row in vehicle.observations {
                let source = row.source_platform?.trimmingCharacters(in: .whitespacesAndNewlines)
                let label = source?.isEmpty == false ? source! : URL(string: row.source_url ?? "")?.host ?? "Source unrecorded"
                sourceVehicles[label, default: []].insert(vehicle.id)
                if let key = ZIPListingRow.sourceKey(row.source_url) { sourceKeys[vehicle.id, default: []].insert(key) }
            }
        }
        func counts(_ values: [String: Set<UUID>]) -> [Count] {
            values.map { Count(id: $0.key, label: $0.key, count: $0.value.count) }.sorted {
                $0.count == $1.count ? $0.id < $1.id : $0.count > $1.count
            }
        }
        makes = counts(makeVehicles); sources = counts(sourceVehicles)
        let matched = listings.filter { row in
            guard let key = ZIPListingRow.sourceKey(row.bat_listing_url) else { return false }
            return sourceKeys[row.vehicle_id]?.contains(key) == true
        }
        linkedVehicleCount = Set(matched.map(\.vehicle_id)).count
        let episodes = Dictionary(grouping: matched, by: { ZIPListingRow.sourceKey($0.bat_listing_url)! })
        listingCount = episodes.count
        var identitiesByHandle: [String: Set<UUID>] = [:]
        for row in matched {
            if let handle = row.seller_username?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
               !handle.isEmpty, let identity = row.seller_external_identity_id {
                identitiesByHandle[handle, default: []].insert(identity)
            }
        }
        var bySeller: [String: [ZIPListingRow]] = [:]
        var names: [String: String] = [:]; var ambiguous = 0
        for rows in episodes.values {
            let handles = Set(rows.compactMap { $0.seller_username?.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }.map { $0.lowercased() })
            let identities = Set(rows.compactMap(\.seller_external_identity_id))
            guard handles.count == 1, identities.count <= 1, Set(rows.map(\.vehicle_id)).count == 1,
                  let handle = handles.first else { ambiguous += 1; continue }
            let knownIdentities = identitiesByHandle[handle] ?? []
            guard !identities.isEmpty || knownIdentities.count <= 1 else { ambiguous += 1; continue }
            let identity = identities.first ?? knownIdentities.first
            let sellerKey = identity.map { "bat:\($0.uuidString.lowercased())" } ?? "bat:\(handle)"
            // Stable representative of the episode; conflicting outcomes are not
            // silently upgraded into a completed sale or a revenue measurement.
            let row = rows.sorted { $0.id.uuidString < $1.id.uuidString }[0]
            bySeller[sellerKey, default: []].append(row)
            names[sellerKey] = rows.compactMap(\.seller_username).sorted().first ?? handle
        }
        ambiguousSellerCount = ambiguous
        sellers = bySeller.map { Seller(id: $0.key, name: names[$0.key]!, listings: $0.value.sorted { $0.id.uuidString < $1.id.uuidString }) }
            .sorted { $0.listings.count == $1.listings.count ? $0.id < $1.id : $0.listings.count > $1.listings.count }
    }
}

struct ZIPActivityView: View {
    let group: CountyZIPGroup
    let window: MapObservationWindow
    let complete: Bool
    var selectedMake: String? = nil
    var outline: [MKOverlay] = []
    @Environment(\.dismiss) private var dismiss
    @State private var fold: ZIPActivityFold?
    @State private var listings: [ZIPListingRow] = []
    @State private var businesses: [ZIPBusinessRow] = []
    @State private var loading = true
    @State private var failed = false
    @State private var loadedObservationIDs: [UUID]?
    #if DEBUG
    @State private var debugVehicleId: UUID?
    @State private var debugVehicleRouteConsumed = false
    @State private var debugSellerHandle: String?
    @State private var debugSellerRouteConsumed = false
    #endif

    var body: some View {
        ScrollView {
          VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 12) {
                    Text("ZIP \(group.id)").font(.largeTitle.bold())
                    Spacer(minLength: 0)
                    if !outline.isEmpty {
                        VStack(spacing: 4) {
                            GeometryReader { proxy in
                                let path = outlinePath(in: proxy.size)
                                path.fill(.blue.opacity(0.12), style: FillStyle(eoFill: true))
                                    .overlay { path.stroke(.blue, lineWidth: 1.5) }
                            }.frame(width: 80, height: 64)
                            Text("ZIP area").font(.caption2).foregroundStyle(.secondary)
                        }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("Census 2020 ZIP area outline for \(group.id)")
                    }
                }
                Text("\(selectedMake ?? "All makes") · historical location cohort").font(.subheadline).foregroundStyle(.secondary)
                Text(window == .all ? "Time filter: All time" : "\(window.label) · auction closes, UTC").font(.subheadline.weight(.medium))
                Text("Captured records · historical coverage incomplete").font(.caption).foregroundStyle(.secondary)
                Text(auctionSpan).font(.caption).foregroundStyle(.secondary)
                if !complete { Text("Area loading · counts are provisional").font(.caption).foregroundStyle(.secondary) }
                HStack(spacing: 0) {
                    metric(group.vehicles.count.formatted(), "Vehicles")
                    metric(loading || failed ? "—" : (fold?.sellers.count ?? 0).formatted(), "BaT sellers")
                    metric(loading || failed ? "—" : (fold?.listingCount ?? 0).formatted(), "Matched listings")
                }.padding(.top, 8)
            }
            if let fold {
                activityCard("Platforms represented") {
                    ForEach(fold.sources) { source in
                        HStack {
                            Text(platformName(source.label)).font(.subheadline.weight(.medium))
                            Spacer()
                            Text("\(source.count.formatted()) vehicles").font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                        }
                    }
                    Text("Captured coverage for this cohort. Dates refer to the matching source auction close, not intake or sale confirmation. A vehicle may appear on several platforms.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                activityCard("Leading Bring a Trailer sellers") {
                    if fold.sellers.isEmpty {
                        Text(loading ? "Reading seller relationships…" : failed ? "Seller records unavailable." : "No sellers linked to these location records.")
                            .foregroundStyle(.secondary)
                    } else {
                        Chart(Array(fold.sellers.prefix(5))) { seller in
                            BarMark(x: .value("Represented listings", seller.listings.count), y: .value("Seller", seller.name))
                                .foregroundStyle(.blue.opacity(0.65))
                                .annotation(position: .trailing) { Text(seller.listings.count.formatted()).font(.caption.monospacedDigit()) }
                        }
                        .chartXAxis(.hidden)
                        .frame(height: CGFloat(min(fold.sellers.count, 5)) * 32 + 8)
                    }
                    if !fold.sellers.isEmpty {
                      NavigationLink("Seller activity and profiles") {
                        List {
                            ForEach(fold.sellers) { seller in
                                NavigationLink {
                                    MarketSellerView(handle: seller.name, area: group.id, areaListings: seller.listings.count)
                                } label: {
                                    LabeledContent(seller.name, value: "\(seller.listings.count.formatted()) in ZIP")
                                }
                            }
                        }
                        .navigationTitle("ZIP \(group.id) sellers")
                      }
                    }
                    if !loading && !failed {
                      Text("\(fold.listingCount) source-matched listings across \(fold.linkedVehicleCount) of \(group.vehicles.count) vehicles. Counts measure represented listings, not completed sales or revenue.")
                        .font(.caption).foregroundStyle(.secondary)
                    }
                    if !loading && !failed && fold.ambiguousSellerCount > 0 {
                        Text("\(fold.ambiguousSellerCount) source episodes have missing or conflicting seller identity.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                activityCard("Vehicle mix") {
                    Chart(Array(fold.makes.prefix(6))) { item in
                        BarMark(x: .value("Vehicles", item.count), y: .value("Make", item.label))
                            .foregroundStyle(.teal.opacity(0.65))
                            .annotation(position: .trailing) { Text(item.count.formatted()).font(.caption.monospacedDigit()) }
                    }
                    .chartXAxis(.hidden)
                    .frame(height: CGFloat(min(fold.makes.count, 6)) * 28 + 16)
                    if fold.makes.count > 6 {
                        DisclosureGroup("All \(fold.makes.count) makes") {
                            ForEach(fold.makes) { item in
                                LabeledContent(item.label, value: item.count.formatted()).font(.subheadline)
                            }
                        }
                    }
                }
            }
            activityCard("Linked businesses") {
                let visible = publicBusinessLinks
                if visible.isEmpty {
                    Text(loading ? "Reading business relationships…" : failed ? "Business records unavailable." : "No public businesses are linked to these vehicles.")
                        .foregroundStyle(.secondary)
                }
                ForEach(visible) { business in
                    VStack(alignment: .leading, spacing: 5) {
                        Text(business.business_name ?? "Public business").font(.subheadline.weight(.semibold))
                        if let type = business.business_type { Text(type.replacingOccurrences(of: "_", with: " ")).font(.caption) }
                        Text(CountyLocationRow.zip(business.zip_code) == group.id ? "Recorded address in this ZIP"
                             : business.zip_code == nil ? "Business ZIP unrecorded" : "Business address is in another ZIP")
                            .font(.caption).foregroundStyle(.secondary)
                        Text("\(Set(businesses.filter { $0.organizations?.id == business.id }.map(\.vehicle_id)).count) linked vehicles in this cohort")
                            .font(.caption).foregroundStyle(.secondary)
                        if let raw = business.source_url, let url = URL(string: raw),
                           ["http", "https"].contains(url.scheme?.lowercased() ?? ""), url.host != nil {
                            Link("Business source", destination: url)
                        }
                    }
                }
                Text("Business addresses are recorded separately from vehicle locations. These links may describe historical work.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if loading { HStack { ProgressView(); Text("Reading seller and business evidence").font(.caption) } }
            if failed { Button("Seller / business records couldn't load · Retry") { Task { await load() } } }
            NavigationLink { CountyZIPVehicles(group: group) } label: { Label("Inspect all \(group.vehicles.count) vehicles", systemImage: "doc.text.magnifyingglass") }
          }.padding(16)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("Area activity").navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        .task(id: observationIDs) {
            if loadedObservationIDs != observationIDs { await load() }
        }
        #if DEBUG
        .navigationDestination(item: $debugVehicleId) { id in
            if let evidence = group.vehicles.first(where: { $0.id == id }) {
                VehicleDetailView(vehicleId: evidence.id.uuidString.lowercased(), embedInNavigationStack: false,
                              mapContext: MapVehicleContext(group: group, evidence: evidence,
                                                            seller: fold?.sellers.first?.name))
            }
        }
        .navigationDestination(item: $debugSellerHandle) { handle in
            MarketSellerView(handle: handle, area: group.id,
                             areaListings: fold?.sellers.first(where: { $0.name == handle })?.listings.count)
        }
        #endif
    }

    private var auctionSpan: String {
        let coverage = AuctionClockCoverage(rows: group.vehicles.flatMap(\.observations))
        let span: String
        if let first = coverage.first, let last = coverage.last {
            span = "Auction closes: \(AuctionLocationClock.label(first)) – \(AuctionLocationClock.label(last)) · UTC"
        } else { span = "Auction close dates unknown" }
        return span + "\n\(coverage.datedVehicles) of \(group.vehicles.count) vehicles have matched auction dates"
            + (coverage.undatedVehicles > 0 ? " · \(coverage.undatedVehicles) undated" : "")
    }

    private var observationIDs: [UUID] { group.vehicles.flatMap { $0.observations.map(\.id) }.sorted { $0.uuidString < $1.uuidString } }

    // Reuse the selected map geometry, including islands and holes. A small
    // vector silhouette needs neither another map renderer nor another fetch.
    private func outlinePath(in size: CGSize) -> Path {
        let polygons = outline.flatMap { area -> [MKPolygon] in
            if let polygon = area as? MKPolygon { return [polygon] }
            return (area as? MKMultiPolygon)?.polygons ?? []
        }
        let bounds = polygons.reduce(MKMapRect.null) { $0.union($1.boundingMapRect) }
        guard !bounds.isNull, bounds.width > 0, bounds.height > 0 else { return Path() }
        let scale = min((Double(size.width) - 6) / bounds.width, (Double(size.height) - 6) / bounds.height)
        guard scale > 0 else { return Path() }
        let x = (Double(size.width) - bounds.width * scale) / 2
        let y = (Double(size.height) - bounds.height * scale) / 2
        return Path { path in
            func append(_ polygon: MKPolygon) {
                guard polygon.pointCount >= 3 else { return }
                let points = polygon.points()
                for index in 0..<polygon.pointCount {
                    let point = CGPoint(x: x + (points[index].x - bounds.minX) * scale,
                                        y: y + (points[index].y - bounds.minY) * scale)
                    if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
                }
                path.closeSubpath()
                for hole in polygon.interiorPolygons ?? [] { append(hole) }
            }
            for polygon in polygons { append(polygon) }
        }
    }

    private func platformName(_ source: String) -> String {
        switch source.lowercased() {
        case "bat", "bringatrailer", "bringatrailer.com", "bring_a_trailer": "Bring a Trailer"
        case "carsandbids", "carsandbids.com", "cars_and_bids": "Cars & Bids"
        default: source
        }
    }

    private func metric(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(value).font(.title2.bold().monospacedDigit())
            Text(label).font(.caption).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func activityCard<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.headline)
            content()
        }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
    }

    private var publicBusinessLinks: [ZIPBusinessRow.Business] {
        ZIPBusinessRow.publicBusinesses(businesses, zip: group.id)
    }

    private func load() async {
        guard !Task.isCancelled else { return }
        loading = true; failed = false
        let previousListings = listings
        let initial = await Task.detached { ZIPActivityFold(group: group, listings: previousListings) }.value
        guard !Task.isCancelled else { return }
        fold = initial
        do {
            async let listingRead: [ZIPListingRow] = readListings(table: "bat_listings",
                selection: "id,vehicle_id,bat_listing_url,seller_username,seller_external_identity_id")
            async let auctionRead: [ZIPListingRow] = readListings(table: "auction_events",
                selection: "id,vehicle_id,bat_listing_url:source_url,seller_username:seller_name")
            async let businessRead: [ZIPBusinessRow] = readBusinesses()
            let result = try await (listingRead, auctionRead, businessRead)
            let sourceListings = result.0 + result.1
            let calculated = await Task.detached { ZIPActivityFold(group: group, listings: sourceListings) }.value
            try Task.checkCancellation()
            listings = sourceListings; businesses = result.2; fold = calculated
            loadedObservationIDs = observationIDs
            NSLog("NukeCapture ZIP %@: %d source listings, %d seller groups, %d public business links",
                  group.id, calculated.listingCount, calculated.sellers.count, publicBusinessLinks.count)
            #if DEBUG
            if let handle = ProcessInfo.processInfo.environment["NUKE_DEBUG_MAP_SELLER"],
               !debugSellerRouteConsumed, calculated.sellers.contains(where: { $0.name == handle }) {
                debugSellerRouteConsumed = true
                debugSellerHandle = handle
            }
            if let target = ProcessInfo.processInfo.environment["NUKE_DEBUG_MAP_PROFILE"], !debugVehicleRouteConsumed {
                debugVehicleRouteConsumed = true
                if let id = UUID(uuidString: target), group.vehicles.contains(where: { $0.id == id }) {
                    debugVehicleId = id
                } else if target == "1", let listing = calculated.sellers.first?.listings.first {
                    debugVehicleId = listing.vehicle_id
                }
            }
            #endif
        } catch {
            guard !Task.isCancelled else { return }
            failed = true
        }
        loading = false
    }

    private func readListings(table: String, selection: String) async throws -> [ZIPListingRow] {
        var result: [ZIPListingRow] = []
        let ids = group.vehicles.map { $0.id.uuidString.lowercased() }.sorted()
        for offset in stride(from: 0, to: ids.count, by: 80) {
            var cursor: String?
            while true {
                try Task.checkCancellation()
                var request = SupabaseService.client.from(table)
                    .select(selection)
                    .in("vehicle_id", values: Array(ids[offset..<min(offset + 80, ids.count)]))
                if let cursor { request = request.gt("id", value: cursor) }
                let page: [ZIPListingRow] = try await request.order("id", ascending: true).limit(500).execute().value
                guard let last = page.last else { break }
                let next = last.id.uuidString.lowercased()
                guard cursor == nil || next > cursor! else { throw URLError(.cannotParseResponse) }
                result.append(contentsOf: page); cursor = next
            }
        }
        return result
    }

    private func readBusinesses() async throws -> [ZIPBusinessRow] {
        var result: [ZIPBusinessRow] = []
        let ids = group.vehicles.map { $0.id.uuidString.lowercased() }.sorted()
        for offset in stride(from: 0, to: ids.count, by: 80) {
            var cursor: String?
            while true {
                try Task.checkCancellation()
                var request = SupabaseService.client.from("organization_vehicles")
                    .select("id,vehicle_id,relationship_type,organizations(id,business_name,business_type,city,state,zip_code,source_url)")
                    .in("vehicle_id", values: Array(ids[offset..<min(offset + 80, ids.count)]))
                    .eq("organizations.is_public", value: true)
                if let cursor { request = request.gt("id", value: cursor) }
                let page: [ZIPBusinessRow] = try await request.order("id", ascending: true).limit(500).execute().value
                guard let last = page.last else { break }
                let next = last.id.uuidString.lowercased()
                guard cursor == nil || next > cursor! else { throw URLError(.cannotParseResponse) }
                result.append(contentsOf: page); cursor = next
            }
        }
        return result
    }
}

private struct MarketSellerAuction: Decodable, Identifiable {
    struct Vehicle: Decodable {
        let id: UUID
        let status: String?
        let deleted_at: String?
        let is_public: Bool
        let year: Int?
        let make: String?
        let model: String?
        let sale_status: String?
        let listing_url: String?
        let listing_kind: String?
    }
    let id: UUID
    let vehicle_id: UUID
    let source_url: String?
    let auction_end_date: String?
    let outcome: String?
    let total_bids: Int?
    let scraped_at: String?
    let vehicles: Vehicle

    var eligible: Bool {
        guard let url = source_url.flatMap(URL.init(string:)),
              url.pathComponents.count == 3, url.pathComponents[1] == "listing" else { return false }
        return vehicles.id == vehicle_id && vehicles.is_public && vehicles.deleted_at == nil
            && !["deleted", "merged", "rejected", "duplicate"].contains(vehicles.status ?? "")
            && vehicles.listing_kind != "non_vehicle_item"
            && url.host?.lowercased().replacingOccurrences(of: "www.", with: "") == "bringatrailer.com"
    }
    var ends: Date? {
        guard let raw = auction_end_date else { return nil }
        let parser = ISO8601DateFormatter()
        parser.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return parser.date(from: raw) ?? ISO8601DateFormatter().date(from: raw)
    }
    var isCapturedLive: Bool {
        guard let ends, ends > Date(), vehicles.sale_status == "auction_live",
              let current = AuctionLocationClock.sourceKey(vehicles.listing_url),
              current == AuctionLocationClock.sourceKey(source_url) else { return false }
        return !["sold", "no_sale", "reserve_not_met"].contains(outcome ?? "")
    }
    var title: String {
        [vehicles.year.map(String.init), vehicles.make, vehicles.model].compactMap { $0 }.joined(separator: " ")
    }
}

/// A source account's captured activity remains inside the market navigation.
/// This is an evidence summary, not a dealer performance grade or a residence.
struct MarketSellerView: View {
    let handle: String
    var area: String? = nil
    var areaListings: Int? = nil
    @State private var auctions: [MarketSellerAuction] = []
    @State private var loading = true
    @State private var failed = false
    @State private var conflicts = 0
    @State private var unkeyed = 0
    @State private var roles: [String] = []
    @State private var participationFailed = false
    @State private var loadedHandle: String?

    private var closed: [MarketSellerAuction] {
        auctions.filter {
            $0.ends.map { $0 <= Date() }
                ?? ["sold", "no_sale", "reserve_not_met"].contains($0.outcome ?? "")
        }
    }
    private var sold: Int { closed.filter { $0.outcome == "sold" }.count }
    private var noSale: Int { closed.filter { ["no_sale", "reserve_not_met"].contains($0.outcome ?? "") }.count }
    private var live: [MarketSellerAuction] { auctions.filter(\.isCapturedLive) }
    private var makes: [(name: String, count: Int)] {
        let vehicles = Dictionary(grouping: auctions, by: \.vehicle_id).values.compactMap(\.first)
        return Dictionary(grouping: vehicles, by: { $0.vehicles.make ?? "Unclassified" })
            .map { (name: $0.key, count: $0.value.count) }
            .sorted { $0.count == $1.count ? $0.name < $1.name : $0.count > $1.count }
    }

    var body: some View {
        List {
            Section {
                Text(handle).font(.title.bold())
                Text("Bring a Trailer account").foregroundStyle(.secondary)
                if let area, let areaListings {
                    Text("\(areaListings) captured listings connect this account to ZIP \(area). Its full captured history is shown below, not just this ZIP.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            SellerMarketProfileSections(handle: handle, areaListings: areaListings, area: area)
            if loading { ProgressView("Reading captured seller history") }
            if failed { Button("Seller history couldn't load · Retry") { Task { await load() } } }
            if !loading && !failed {
                Section("Participation") {
                    Text(((auctions.isEmpty ? [] : ["Seller"]) + roles).joined(separator: " · ")).font(.headline)
                    if participationFailed {
                        Button("Participation evidence couldn't load · Retry") { Task { await load() } }
                    }
                    Text("Roles observed in captured public source records. An unobserved role is unknown, not absent.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section("Selling activity") {
                    LabeledContent("Captured auctions", value: auctions.count.formatted())
                    LabeledContent("Reported sold results", value: sold.formatted())
                    LabeledContent("Reported no-sale results", value: noSale.formatted())
                    LabeledContent("Closed results unresolved", value: (closed.count - sold - noSale).formatted())
                    LabeledContent("Auction dates unknown", value: auctions.filter { $0.ends == nil }.count.formatted())
                    if let first = closed.compactMap(\.ends).min(), let last = closed.compactMap(\.ends).max() {
                        Text("\(AuctionLocationClock.label(first)) – \(AuctionLocationClock.label(last)) · UTC")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Section("Captured live auctions") {
                    if live.isEmpty {
                        Text("No currently live auction is confirmed by these captures. This does not establish that the seller has none on the source.")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    ForEach(live) { auction in
                        NavigationLink {
                            VehicleDetailView(vehicleId: auction.vehicle_id.uuidString.lowercased(), embedInNavigationStack: false)
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(auction.title)
                                if let ends = auction.ends {
                                    Text("Ends \(ends.formatted(date: .abbreviated, time: .shortened))").font(.caption).foregroundStyle(.secondary)
                                }
                                if let raw = auction.scraped_at, let day = AuctionLocationClock.day(raw) {
                                    Text("Source checked \(AuctionLocationClock.label(day))").font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
                Section("Recorded vehicle mix") {
                    Chart(makes, id: \.name) { item in
                        BarMark(x: .value("Vehicles", item.count), y: .value("Make", item.name))
                            .annotation(position: .trailing) { Text(item.count.formatted()).font(.caption) }
                    }.frame(height: CGFloat(makes.count) * 28 + 16)
                    Text("Distinct captured vehicles, using their current recorded make. This is specialization evidence, not a price or performance benchmark.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Section {
                DisclosureGroup("Inspect captured auctions") {
                    ForEach(auctions) { auction in
                        NavigationLink(auction.title) {
                            VehicleDetailView(vehicleId: auction.vehicle_id.uuidString.lowercased(), embedInNavigationStack: false)
                        }
                    }
                }
                DisclosureGroup("Source evidence") {
                    if let escaped = handle.addingPercentEncoding(withAllowedCharacters: .alphanumerics),
                       let url = URL(string: "https://bringatrailer.com/member/\(escaped)/") {
                        Link("Open publisher profile", destination: url)
                    }
                }
                Text("Captured public history · All time. Source coverage is incomplete. \(conflicts) conflicting episodes and \(unkeyed) unkeyed rows are withheld. Relative ZIP, county and national performance has not been established.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .navigationTitle(handle).navigationBarTitleDisplayMode(.inline)
        .task(id: handle) { if loadedHandle != handle { await load() } }
    }

    private func load() async {
        loading = true; failed = false; auctions = []; roles = []; conflicts = 0; unkeyed = 0
        participationFailed = false
        defer { loading = false }
        do {
            var rows: [MarketSellerAuction] = []; var cursor: String?
            while true {
                try Task.checkCancellation()
                var request = SupabaseService.client.from("auction_events")
                    .select("id,vehicle_id,source_url,auction_end_date,outcome,total_bids,scraped_at,vehicles!inner(id,status,deleted_at,is_public,year,make,model,sale_status,listing_url,listing_kind)")
                    .eq("source", value: "bat").eq("seller_name", value: handle)
                    .eq("vehicles.is_public", value: true).is("vehicles.deleted_at", value: nil)
                    .or("and(or(status.is.null,status.not.in.(deleted,merged,rejected,duplicate)),or(listing_kind.is.null,listing_kind.neq.non_vehicle_item))", referencedTable: "vehicles")
                if let cursor { request = request.gt("id", value: cursor) }
                let page: [MarketSellerAuction] = try await request.order("id", ascending: true).limit(500).execute().value
                guard let last = page.last else { break }
                let next = last.id.uuidString.lowercased()
                guard cursor == nil || next > cursor! else { throw URLError(.cannotParseResponse) }
                rows.append(contentsOf: page.filter(\.eligible)); cursor = next
            }
            try Task.checkCancellation()
            unkeyed = rows.filter { AuctionLocationClock.sourceKey($0.source_url) == nil }.count
            let keyed = rows.filter { AuctionLocationClock.sourceKey($0.source_url) != nil }
            let groups = Dictionary(grouping: keyed) { AuctionLocationClock.sourceKey($0.source_url)! }
            let consistent = groups.values.filter {
                Set($0.map(\.vehicle_id)).count == 1 && Set($0.compactMap(\.outcome)).count <= 1
                    && Set($0.compactMap(\.ends)).count <= 1
            }
            conflicts = groups.count - consistent.count
            auctions = consistent.compactMap { group in
                group.sorted {
                    let lhs = ($0.ends == nil ? 0 : 1) + ($0.outcome == nil ? 0 : 1)
                    let rhs = ($1.ends == nil ? 0 : 1) + ($1.outcome == nil ? 0 : 1)
                    return lhs == rhs ? $0.id.uuidString < $1.id.uuidString : lhs > rhs
                }.first
            }
                .sorted { ($0.auction_end_date ?? "") > ($1.auction_end_date ?? "") }
            loadedHandle = handle
        } catch {
            guard !Task.isCancelled else { return }
            failed = true
            NSLog("NukeCapture native seller history failed: %@", String(describing: error))
        }
        do {
            async let bidding = hasPublicActivity(table: "auction_comments", actor: "author_username", kind: "bid")
            async let discussion = hasPublicActivity(table: "auction_comments", actor: "author_username", kind: "discussion")
            async let buying = hasPublicActivity(table: "bat_listings", actor: "buyer_username", kind: "sold")
            let activity = try await (bidding, discussion, buying)
            try Task.checkCancellation()
            roles = [(activity.0, "Bidder"), (activity.1, "Commentator"), (activity.2, "Published winning buyer")]
                .filter(\.0).map(\.1)
        } catch {
            guard !Task.isCancelled else { return }
            participationFailed = true
        }
    }

    private func hasPublicActivity(table: String, actor: String, kind: String) async throws -> Bool {
        struct Row: Decodable { let id: UUID }
        var request = SupabaseService.client.from(table)
            .select("id,vehicles!inner(id)").eq(actor, value: handle)
            .eq("vehicles.is_public", value: true).is("vehicles.deleted_at", value: nil)
            .or("and(or(status.is.null,status.not.in.(deleted,merged,rejected,duplicate)),or(listing_kind.is.null,listing_kind.neq.non_vehicle_item))", referencedTable: "vehicles")
        if table == "auction_comments" {
            request = request.eq("platform", value: "bat")
                .like("source_url", pattern: "https://bringatrailer.com/listing/%")
            request = kind == "bid" ? request.eq("comment_type", value: "bid") : request.neq("comment_type", value: "bid")
        } else {
            request = request.eq("listing_status", value: "sold")
                .like("bat_listing_url", pattern: "https://bringatrailer.com/listing/%")
        }
        let rows: [Row] = try await request.limit(1).execute().value
        return !rows.isEmpty
    }
}

struct MapVehicleContext {
    let vehicleTitle: String
    let cohortVehicleCount: Int
    let make: String?
    let makeVehicleCount: Int
    let zip: String
    let observationCount: Int
    let sources: [String]
    let firstDate: Date?
    let latestDate: Date?
    let latestAuctionClose: Date?
    let sourceURLs: [String]
    let seller: String?
    init(group: CountyZIPGroup, evidence: CountyVehicleEvidence, seller: String? = nil) {
        vehicleTitle = evidence.vehicle.title
        cohortVehicleCount = group.vehicles.count
        make = evidence.vehicle.make?.trimmingCharacters(in: .whitespacesAndNewlines)
        makeVehicleCount = group.vehicles.filter {
            guard let name = evidence.vehicle.make?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else { return false }
            return $0.vehicle.make?.trimmingCharacters(in: .whitespacesAndNewlines).caseInsensitiveCompare(name) == .orderedSame
        }.count
        zip = group.label
        observationCount = evidence.observations.count
        sources = Set(evidence.observations.compactMap(\.source_platform)).sorted()
        firstDate = evidence.observations.compactMap(\.observedDate).min()
        latestDate = evidence.observations.compactMap(\.observedDate).max()
        latestAuctionClose = evidence.observations.compactMap { $0.auctionClock.date }.max()
        sourceURLs = Set(evidence.observations.filter { $0.source_type == "listing" }
            .compactMap(\.source_url).filter { AuctionLocationClock.sourceKey($0) != nil }).sorted()
        self.seller = seller
    }
}

struct CountyZIPVehicles: View {
    let group: CountyZIPGroup
    var body: some View {
        List {
            Section {
                Text("\(group.vehicles.count.formatted()) vehicles seen here in the past")
                    .font(.subheadline).foregroundStyle(.secondary)
                if !group.isZIP {
                    Text("We know the county for these, but not the exact ZIP code.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            ForEach(group.vehicles) { evidence in
                Section {
                    NavigationLink {
                        VehicleDetailView(vehicleId: evidence.id.uuidString.lowercased(), embedInNavigationStack: false,
                                          mapContext: MapVehicleContext(group: group, evidence: evidence))
                    } label: {
                        NukeVehicleCard(size: .row, photoURL: NukeImage.thumb(evidence.vehicle.primary_image_url, width: 300),
                                        maxPixel: 300,
                                        name: evidence.vehicle.title.isEmpty ? "Vehicle record" : evidence.vehicle.title,
                                        year: evidence.vehicle.year, make: evidence.vehicle.make, model: evidence.vehicle.model,
                                        detail: evidence.observations.first?.auctionClock.date
                                            .map { "Auction close: \(AuctionLocationClock.label($0)) · UTC" }
                                            ?? "Auction close date unknown",
                                        vehicleId: evidence.id.uuidString)
                    }
                    DisclosureGroup("Location evidence · \(evidence.observations.count)") {
                        ForEach(evidence.observations) { row in
                            VStack(alignment: .leading, spacing: 5) {
                                Text([row.source_platform, row.city, row.postal_code].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                                    .font(.subheadline)
                                if let date = row.auctionClock.date {
                                    Text("Auction close: \(AuctionLocationClock.label(date)) · UTC")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                Text(row.auctionClock.note).font(.caption).foregroundStyle(.secondary)
                                Text("\(row.auctionClock.evidenceIDs.count) matching auction records")
                                    .font(.caption).foregroundStyle(.secondary)
                                if let date = row.observedDate {
                                    Text("Location recorded: \(date.formatted(date: .abbreviated, time: .shortened))")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                if let precision = row.precision {
                                    Text("Location precision: \(precision)").font(.caption).foregroundStyle(.secondary)
                                }
                                if let raw = row.source_url, let url = URL(string: raw),
                                   ["https", "http"].contains(url.scheme?.lowercased() ?? ""), url.host != nil {
                                    Link("Open location source", destination: url).font(.subheadline)
                                }
                            }.padding(.vertical, 4)
                        }
                    }
                }
            }
        }
        .navigationTitle(group.label)
        .navigationBarTitleDisplayMode(.inline)
    }
}

// Fixed count bands keep the meaning stable while changing region/date/make.
enum ZIPMapPalette {
    static let labels = ["1–4", "5–19", "20–99", "100+"]
    static func bin(_ count: Int) -> Int {
        count < 5 ? 0 : count < 20 ? 1 : count < 100 ? 2 : 3
    }
    static func color(bin: Int) -> UIColor {
        let tones: [(Double, Double, Double, Double)] = [
            (0.38, 0.72, 0.84, 0.22), (0.20, 0.58, 0.77, 0.32),
            (0.10, 0.40, 0.66, 0.42), (0.08, 0.25, 0.52, 0.54)
        ]
        let c = tones[max(0, min(tones.count - 1, bin))]
        return UIColor(red: c.0, green: c.1, blue: c.2, alpha: c.3)
    }
}

// ─── The MKMapView choropleth ────────────────────────────────────────────────────
struct CountyChoropleth: UIViewRepresentable {
    let counts: [String: Int]
    var geometry: [MKOverlay]? = nil
    var focus: MKMapRect? = nil
    var highlighted: String? = nil
    var areaLabels: [ZIPAreaLabel] = []
    var pulses: [ZIPPulseAnnotation] = []
    var drawsAreas = true
    var listingGeography = false
    var onUserCamera: ((MKCoordinateRegion) -> Void)? = nil
    var onScaleChange: ((GeographicScale) -> Void)? = nil
    var onViewportChange: ((ZIPMapViewport) -> Void)? = nil
    var onCountyFocus: ((String) -> Void)? = nil
    let onTap: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView()
        map.delegate = context.coordinator
        let configuration = MKStandardMapConfiguration(emphasisStyle: .default)
        configuration.pointOfInterestFilter = .excludingAll
        map.preferredConfiguration = configuration
        map.showsCompass = false
        if let focus {
            map.setVisibleMapRect(focus, edgePadding: UIEdgeInsets(top: 80, left: 20, bottom: 120, right: 20), animated: false)
        } else {
            map.region = MKCoordinateRegion(
                center: CLLocationCoordinate2D(latitude: 39.5, longitude: -98.35),
                span: MKCoordinateSpan(latitudeDelta: 34, longitudeDelta: 44))
        }
        let tap = UITapGestureRecognizer(target: context.coordinator,
                                         action: #selector(Coordinator.handleTap(_:)))
        map.addGestureRecognizer(tap)
        context.coordinator.attach(map)   // parse + add overlays off-main
        return map
    }

    func updateUIView(_ map: MKMapView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.applyGeometry(map)
        context.coordinator.applyCountsIfReady(map)
        context.coordinator.applyPulses(map)
    }

    final class Coordinator: NSObject, MKMapViewDelegate {
        var parent: CountyChoropleth
        private var overlays: [MKOverlay] = []
        private var appliedHighlight: String?
        private var suppliedIDs: [ObjectIdentifier] = []
        private var labelIDs: [String] = []
        private var pulseIDs: [String] = []
        private var renderedBands: [Int: MKMultiPolygon] = [:]
        private var bandMembers: [Int: [ObjectIdentifier]] = [:]
        private var selectionOverlay: MKMultiPolygon?
        private var countyHitAreas: [MKOverlay] = []
        private var countyContext: MKMultiPolygon?
        private var countyContextIDs: [ObjectIdentifier] = []
        private var reportedViewport: String?
        private var appliedFocus: MKMapRect?
        private var gestureMoved = false
        init(_ parent: CountyChoropleth) { self.parent = parent }

        // Parse the bundled polygons once, off the main thread, then add them.
        func attach(_ map: MKMapView) {
            applyGeometry(map)
            // Listing geography already supplies the current level's immutable shapes.
            guard !parent.listingGeography else { return }
            DispatchQueue.global(qos: .userInitiated).async { [weak self, weak map] in
                let parsed = Self.parseOverlays()
                DispatchQueue.main.async {
                    guard let self, let map else { return }
                    self.countyHitAreas = parsed
                    if self.parent.geometry == nil {
                        self.overlays = parsed
                    }
                    self.applyCountsIfReady(map)
                    self.reportRegion(map)
                }
            }
        }

        func applyGeometry(_ map: MKMapView) {
            if let focus = parent.focus,
               appliedFocus?.origin.x != focus.origin.x || appliedFocus?.origin.y != focus.origin.y ||
                appliedFocus?.size.width != focus.size.width || appliedFocus?.size.height != focus.size.height {
                appliedFocus = focus
                map.setVisibleMapRect(focus, edgePadding: UIEdgeInsets(top: min(130, map.bounds.height * 0.16), left: 16,
                                                                 bottom: min(130, map.bounds.height * 0.16), right: 16), animated: false)
            }
            guard let geometry = parent.geometry else { return }
            let ids = geometry.map { ObjectIdentifier($0 as AnyObject) }
            if ids != suppliedIDs {
                overlays = geometry; suppliedIDs = ids
            }
            applyLabels(map)
        }

        private func applyLabels(_ map: MKMapView) {
            // Regional views communicate through areas, not a field of badges.
            // At neighborhood scale keep only readable, separated ZIP names.
            let visible = map.bounds.inset(by: UIEdgeInsets(top: 170, left: 32, bottom: 140, right: 32))
            var occupied: [CGRect] = []
            let center = CGPoint(x: map.bounds.midX, y: map.bounds.midY)
            let allowsUnselected = parent.listingGeography || map.region.span.longitudeDelta <= 0.35
            let candidates = parent.areaLabels.compactMap { area -> (area: ZIPAreaLabel, point: CGPoint, distance: CGFloat)? in
                guard parent.drawsAreas, parent.counts[area.zip, default: 0] > 0,
                      allowsUnselected || area.zip == parent.highlighted else { return nil }
                let point = map.convert(area.coordinate, toPointTo: map)
                guard visible.contains(point) else { return nil }
                let dx = point.x - center.x, dy = point.y - center.y
                return (area, point, dx * dx + dy * dy)
            }.sorted {
                if ($0.area.zip == parent.highlighted) != ($1.area.zip == parent.highlighted) { return $0.area.zip == parent.highlighted }
                return $0.distance < $1.distance
            }
            var labels: [ZIPAreaLabel] = []
            for (area, point, _) in candidates {
                let frame = CGRect(x: point.x - 38, y: point.y - 20, width: 76, height: 40)
                guard !occupied.contains(where: { $0.intersects(frame) }) else { continue }
                occupied.append(frame); labels.append(area)
                if labels.count == 8 { break }
            }
            let keys = labels.map { "\($0.zip):\(parent.counts[$0.zip, default: 0]):\($0.zip == parent.highlighted)" }
            if keys != labelIDs {
                map.removeAnnotations(map.annotations.filter { $0 is ZIPAreaLabel }); labelIDs = keys
                map.addAnnotations(labels)
            }
        }

        /// Pulsing dots for ZIPs with real last-24h activity; replaced only when the set actually changes.
        func applyPulses(_ map: MKMapView) {
            let keys = parent.pulses.map(\.key)
            guard keys != pulseIDs else { return }
            pulseIDs = keys
            map.removeAnnotations(map.annotations.filter { $0 is ZIPPulseAnnotation })
            map.addAnnotations(parent.pulses)
        }

        private func polygons(_ overlay: MKOverlay) -> [MKPolygon] {
            if let polygon = overlay as? MKPolygon { return [polygon] }
            return (overlay as? MKMultiPolygon)?.polygons ?? []
        }

        // Hundreds of independent overlay renderers exhausted MapKit's Metal
        // resources on selection. Draw at most four shared color layers instead;
        // retain the original individual ZIP shapes for exact tap hit-testing.
        func applyCountsIfReady(_ map: MKMapView) {
            var groups: [Int: [MKOverlay]] = [:]
            if parent.drawsAreas {
                // The nationwide cohort spans orders of magnitude. Color by log share of the current
                // maximum at this level; the labels and drill always show the exact counts.
                let ceiling = log1p(Double(parent.counts.values.max() ?? 1))
                for area in overlays {
                    let count = parent.counts[(area as? MKShape)?.title ?? "", default: 0]
                    if count > 0 {
                        let bin = parent.listingGeography
                            ? min(3, Int(4 * log1p(Double(count)) / ceiling)) : ZIPMapPalette.bin(count)
                        groups[bin, default: []].append(area)
                    }
                }
            }
            for bin in ZIPMapPalette.labels.indices {
                let members = groups[bin] ?? []
                let ids = members.map { ObjectIdentifier($0 as AnyObject) }
                if ids == bandMembers[bin, default: []] { continue }
                if let previous = renderedBands.removeValue(forKey: bin) { map.removeOverlay(previous) }
                bandMembers[bin] = ids
                let parts = members.flatMap { polygons($0) }
                if !parts.isEmpty {
                    let layer = MKMultiPolygon(parts); layer.title = "band:\(bin)"
                    renderedBands[bin] = layer; map.addOverlay(layer)
                }
            }
            let selected = parent.drawsAreas ? parent.highlighted : nil
            let area = overlays.first { ($0 as? MKShape)?.title == selected }
            if selected != appliedHighlight || selectionOverlay?.polygons.first !== area.flatMap({ polygons($0).first }) {
                if let previous = selectionOverlay { map.removeOverlay(previous) }
                selectionOverlay = nil
                appliedHighlight = selected
                if let area, selected != nil {
                    let outline = MKMultiPolygon(polygons(area)); outline.title = "selection"
                    selectionOverlay = outline; map.addOverlay(outline)
                }
                reportRegion(map)
            }
        }

        private func recolor(_ renderer: MKOverlayRenderer, _ overlay: MKOverlay) {
            let title = (overlay as? MKShape)?.title ?? ""
            let bin = title.hasPrefix("band:") ? Int(title.dropFirst(5)) : nil
            if let r = renderer as? MKOverlayPathRenderer {
                r.fillColor = bin.map { ZIPMapPalette.color(bin: $0) } ?? .clear
                r.strokeColor = title == "selection" ? .systemBlue
                    : title == "county-context" ? UIColor.secondaryLabel.withAlphaComponent(0.45)
                    : UIColor.systemBlue.withAlphaComponent(0.20)
                r.lineWidth = title == "selection" ? 0.8 : title == "county-context" ? 0.6 : 0.25
                if title == "county-context" { r.lineDashPattern = [3, 4] }
            }
        }

        // MKMapViewDelegate — color each county on first render from current counts.
        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            if let mp = overlay as? MKMultiPolygon {
                let r = MKMultiPolygonRenderer(multiPolygon: mp)
                recolor(r, overlay)
                return r
            }
            guard let polygon = overlay as? MKPolygon else {
                // An overlay type we never add: draw nothing rather than crash.
                return MKOverlayRenderer(overlay: overlay)
            }
            let r = MKPolygonRenderer(polygon: polygon)
            recolor(r, overlay)
            return r
        }

        func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            if let pulse = annotation as? ZIPPulseAnnotation {
                let view = (mapView.dequeueReusableAnnotationView(withIdentifier: "zip-pulse") as? ZIPPulseView)
                    ?? ZIPPulseView(annotation: pulse, reuseIdentifier: "zip-pulse")
                view.annotation = pulse
                view.configure(pulse)
                return view
            }
            guard let area = annotation as? ZIPAreaLabel else { return nil }
            let view = mapView.dequeueReusableAnnotationView(withIdentifier: "zip-name") ?? MKAnnotationView(annotation: area, reuseIdentifier: "zip-name")
            view.annotation = area
            view.subviews.forEach { $0.removeFromSuperview() }
            let label = UILabel()
            label.text = parent.listingGeography ? parent.counts[area.zip]?.formatted(.number.notation(.compactName)) : area.zip
            label.font = .monospacedSystemFont(ofSize: 11, weight: .semibold)
            label.textColor = .label; label.backgroundColor = UIColor.systemBackground.withAlphaComponent(0.80)
            label.sizeToFit(); view.frame.size = CGSize(width: label.bounds.width + 8, height: 22)
            label.frame = view.bounds; label.textAlignment = .center; view.addSubview(label)
            view.displayPriority = .defaultLow
            view.collisionMode = .rectangle
            view.layer.cornerRadius = 5; view.clipsToBounds = true
            view.accessibilityLabel = parent.listingGeography
                ? "\(area.zip), \(parent.counts[area.zip, default: 0]) listed vehicles"
                : "ZIP \(area.zip), \(parent.counts[area.zip, default: 0]) vehicles with location evidence"
            return view
        }

        func mapView(_ mapView: MKMapView, didSelect annotation: MKAnnotation) {
            if let area = annotation as? ZIPAreaLabel { parent.onTap(area.zip) }
            if let pulse = annotation as? ZIPPulseAnnotation {
                mapView.deselectAnnotation(pulse, animated: false)
                parent.onTap(pulse.zip)
            }
        }

        func mapViewDidChangeVisibleRegion(_ mapView: MKMapView) {
            guard parent.onUserCamera != nil, !gestureMoved else { return }
            gestureMoved = (mapView.subviews.first?.gestureRecognizers ?? []).contains { $0.state == .began || $0.state == .changed }
        }

        func mapView(_ mapView: MKMapView, regionDidChangeAnimated animated: Bool) {
            applyLabels(mapView)
            if gestureMoved {
                gestureMoved = false
                parent.onUserCamera?(mapView.region)
            }
            if !parent.listingGeography { reportRegion(mapView) }
        }

        private func reportRegion(_ mapView: MKMapView) {
            let scale = GeographicScale.forSpan(mapView.region.span.longitudeDelta)
            let bounds = mapView.visibleMapRect
            let center = MKMapPoint(mapView.region.center)
            let visible = mapView.region.span.longitudeDelta < 4
                ? countyHitAreas.filter { Self.intersects($0, bounds) }.sorted {
                    let a = $0.boundingMapRect; let b = $1.boundingMapRect
                    return hypot(a.midX - center.x, a.midY - center.y) < hypot(b.midX - center.x, b.midY - center.y)
                } : []
            let ids = visible.map { ObjectIdentifier($0 as AnyObject) }
            if ids != countyContextIDs {
                if let previous = countyContext { mapView.removeOverlay(previous) }
                countyContextIDs = ids; countyContext = nil
                let parts = visible.flatMap { polygons($0) }
                if !parts.isEmpty {
                    let outline = MKMultiPolygon(parts); outline.title = "county-context"
                    countyContext = outline; mapView.addOverlay(outline, level: .aboveRoads)
                }
            }
            var seen = Set<String>()
            let counties = visible.compactMap { ($0 as? MKShape)?.title }.filter { seen.insert($0).inserted }
            // Inspecting a ZIP needs its whole captured cohort even when its
            // polygon extends into a county beyond the current screen.
            let selectedArea = overlays.first { ($0 as? MKShape)?.title == parent.highlighted }
            let selectedCounties = selectedArea.map { area in
                countyHitAreas.filter { Self.intersects($0, area.boundingMapRect) }
                    .compactMap { ($0 as? MKShape)?.title }
            } ?? []
            let viewport = ZIPMapViewport(counties: counties, selectedCounties: selectedCounties, bounds: bounds)
            let signature = "\(viewport.key):\(selectedCounties.sorted()):\(bounds.origin.x):\(bounds.origin.y):\(bounds.width):\(bounds.height)"
            guard signature != reportedViewport else { return }
            reportedViewport = signature
            NSLog("NukeCapture viewport: %@, selected ZIP partitions %@", viewport.key, selectedCounties.joined(separator: ","))
            DispatchQueue.main.async { [weak self] in
                self?.parent.onScaleChange?(scale)
                self?.parent.onViewportChange?(viewport)
            }
        }

        // Tap → the county containing the point (bbox pre-filter, then path hit-test).
        @objc func handleTap(_ gr: UITapGestureRecognizer) {
            guard let map = gr.view as? MKMapView else { return }
            let mapPoint = MKMapPoint(map.convert(gr.location(in: map), toCoordinateFrom: map))
            for o in overlays where o.boundingMapRect.contains(mapPoint) {
                if !parent.drawsAreas { continue }
                if parent.listingGeography, parent.counts[(o as? MKShape)?.title ?? "", default: 0] == 0 { continue }
                if (o as? MKShape)?.title?.hasPrefix("county:") == true { continue }
                if let poly = o as? MKPolygon, Self.contains(poly, mapPoint) {
                    parent.onTap(poly.title ?? ""); return
                }
                if let mpoly = o as? MKMultiPolygon {
                    for poly in mpoly.polygons where Self.contains(poly, mapPoint) {
                        parent.onTap(mpoly.title ?? ""); return
                    }
                }
            }
            // A county is only a read partition; selecting it opens ZIP evidence
            // on this same canvas, without an intermediate county page.
            if let county = countyHitAreas.first(where: { Self.contains($0, mapPoint) }),
               let fips = (county as? MKShape)?.title {
                parent.onCountyFocus?(fips)
            }
        }

        nonisolated static func contains(_ overlay: MKOverlay, _ point: MKMapPoint) -> Bool {
            guard overlay.boundingMapRect.contains(point) else { return false }
            if let polygon = overlay as? MKPolygon { return contains(polygon, point) }
            if let polygons = overlay as? MKMultiPolygon { return polygons.polygons.contains { contains($0, point) } }
            return false
        }

        // A county's bounding box may cover a neighboring county. Admit actual
        // polygon intersections, including edges crossing the screen with no
        // polygon vertex or screen corner inside the other shape.
        nonisolated static func intersects(_ overlay: MKOverlay, _ rect: MKMapRect) -> Bool {
            guard overlay.boundingMapRect.intersects(rect) else { return false }
            let polygons = (overlay as? MKPolygon).map { [$0] } ?? (overlay as? MKMultiPolygon)?.polygons ?? []
            let corners = [MKMapPoint(x: rect.minX, y: rect.minY), MKMapPoint(x: rect.maxX, y: rect.minY),
                           MKMapPoint(x: rect.maxX, y: rect.maxY), MKMapPoint(x: rect.minX, y: rect.maxY)]
            for polygon in polygons where polygon.boundingMapRect.intersects(rect) {
                if corners.contains(where: { contains(polygon, $0) }) { return true }
                let points = polygon.points(); let count = polygon.pointCount
                guard count > 0 else { continue }
                for i in 0..<count {
                    let a = points[i]; let b = points[(i + 1) % count]
                    if rect.contains(a) { return true }
                    var lower = 0.0; var upper = 1.0
                    let dx = b.x - a.x; let dy = b.y - a.y
                    let edges = [(-dx, a.x - rect.minX), (dx, rect.maxX - a.x),
                                 (-dy, a.y - rect.minY), (dy, rect.maxY - a.y)]
                    var crosses = true
                    for (direction, distance) in edges {
                        if direction == 0 { if distance < 0 { crosses = false; break } }
                        else {
                            let t = distance / direction
                            if direction < 0 { lower = max(lower, t) } else { upper = min(upper, t) }
                            if lower > upper { crosses = false; break }
                        }
                    }
                    if crosses { return true }
                }
            }
            return false
        }

        nonisolated private static func contains(_ poly: MKPolygon, _ mp: MKMapPoint) -> Bool {
            let r = MKPolygonRenderer(polygon: poly)
            r.createPath()
            return r.path?.contains(r.point(for: mp), using: .evenOdd) ?? false
        }

        nonisolated static func parseOverlays(resource: String = "us-counties") -> [MKOverlay] {
            guard let url = Bundle.main.url(forResource: resource, withExtension: "geojson"),
                  let data = try? Data(contentsOf: url),
                  let objs = try? MKGeoJSONDecoder().decode(data) else { return [] }
            var out: [MKOverlay] = []
            for case let f as MKGeoJSONFeature in objs {
                let fips = f.identifier ?? Self.fipsFromProps(f.properties)
                for g in f.geometry {
                    if let p = g as? MKPolygon { p.title = fips; out.append(p) }
                    else if let mp = g as? MKMultiPolygon { mp.title = fips; out.append(mp) }
                }
            }
            return out
        }

        nonisolated private static func fipsFromProps(_ data: Data?) -> String {
            guard let data, let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let f = obj["fips"] as? String else { return "" }
            return f
        }
    }
}

// ─── Make picker — "where are the most ___" ──────────────────────────────────────
// Facets from the region's already-read evidence. Opening this control performs
// no extra database query and does not replace the selected geographic/time lens.
struct MakePickerSheet: View {
    @Binding var selected: String?
    @Environment(\.dismiss) private var dismiss
    let makes: [ZIPActivityFold.Count]
    var additionalMakes = Set<String>()
    var showsCounts = true
    var title = "Makes in this area"
    @State private var query = ""

    private struct Choice: Identifiable {
        let label: String
        let count: Int?
        var id: String { label.lowercased() }
    }

    private var filtered: [Choice] {
        let query = query.trimmingCharacters(in: .whitespaces).lowercased()
        var choices = makes.map { Choice(label: $0.label, count: $0.count) }
        var known = Set(choices.map(\.id))
        for name in additionalMakes.sorted() where known.insert(name.lowercased()).inserted {
            choices.append(Choice(label: name, count: nil))
        }
        if !showsCounts { choices.sort { $0.id < $1.id } }
        return query.isEmpty ? choices : choices.filter { $0.id.contains(query) }
    }

    var body: some View {
        NavigationStack {
            List {
                Button {
                    selected = nil; dismiss()
                } label: {
                    HStack {
                        Text("All makes").fontWeight(.semibold)
                        Spacer()
                        if selected == nil { Image(systemName: "checkmark").foregroundStyle(.tint) }
                    }
                }
                ForEach(filtered) { m in
                    Button {
                        selected = m.label; dismiss()
                    } label: {
                        HStack {
                            MakeIdentityView(make: m.label).markGroundFollowsScheme().foregroundStyle(.primary)
                            Spacer()
                            if showsCounts, let count = m.count {
                                Text(count.formatted())
                                    .font(.system(.footnote, design: .monospaced)).foregroundStyle(.secondary)
                            }
                            if selected?.caseInsensitiveCompare(m.label) == .orderedSame { Image(systemName: "checkmark").foregroundStyle(.tint) }
                        }
                    }
                }
            }
            .searchable(text: $query, prompt: "Make")
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}
