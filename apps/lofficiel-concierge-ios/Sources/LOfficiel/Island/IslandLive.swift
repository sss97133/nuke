// IslandLive.swift — one store for the island's live state.
//
// Reads the public island views with PostgREST, keeps the last good answer on
// disk so the hub opens instantly with no signal, and polls v_island_changes
// (one row: the newest timestamp of each island ledger) every minute while the
// app is open, refetching only the sets whose ledger moved. The
// daily jobs write villa calendars and booking values at 05:15 island time and
// restaurant covers at 16:00, so "live" here means: show every number with its
// as-of, swap it the moment a new row lands, and never animate an old number as
// if it had just changed.

import Foundation
import SwiftUI

enum IslandEndpoint {
    static let pins = "v_island_pin"
    static let nights = "v_unit_nights"
    static let rates = "v_unit_rates"
    static let listing = "v_unit_listing"
    static let venueNight = "v_venue_night"
    /// Yachts of 24 m and over heard by radio near the island.
    static let vessels = "v_island_vessel"
    static let villaModels = "v_island_villa_model"
    /// A letter for each villa's next 60 nights.
    static let villaNights = "v_island_villa_nights"
    /// The lowest published price a night of each villa, by season.
    static let villaPrices = "v_island_villa_price"
    /// Rental cars, each with its weeks and their price.
    static let cars = "v_island_car"
    /// Restaurants, shops, hotels, food shops and things to do, one row per place.
    static let places = "v_island_place"
    static let beaches = "v_island_beach"
    /// Taxis, pharmacies, doctors, banks, ferries.
    static let services = "v_island_service"
}

enum LooseDate {
    private static let isoFrac: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return f
    }()
    private static let iso: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime]; return f
    }()
    private static let pg: DateFormatter = {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss.SSSSSSXXXXX"; return f
    }()
    private static let pgShort: DateFormatter = {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm:ssXXXXX"; return f
    }()
    private static let day: DateFormatter = {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC"); f.dateFormat = "yyyy-MM-dd"; return f
    }()
    static func parse(_ s: String?) -> Date? {
        guard let s, !s.isEmpty else { return nil }
        if s.count == 10 { return day.date(from: s) }
        let t = s.replacingOccurrences(of: " ", with: "T")
        if let d = isoFrac.date(from: t) ?? iso.date(from: t) { return d }
        let fixed = s.hasSuffix("+00") ? s + ":00" : s
        return pg.date(from: fixed) ?? pgShort.date(from: fixed) ?? isoFrac.date(from: fixed.replacingOccurrences(of: " ", with: "T"))
    }
    static func dayString(_ d: Date) -> String { day.string(from: d) }
}

/// An id PostgREST may send as a number (bigint) or a string (uuid, text).
struct LooseID: Codable, Hashable {
    let value: String
    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let s = try? c.decode(String.self) { value = s }
        else if let i = try? c.decode(Int64.self) { value = String(i) }
        else { value = String(try c.decode(Double.self)) }
    }
    func encode(to encoder: Encoder) throws { var c = encoder.singleValueContainer(); try c.encode(value) }
}

/// Decodes a number whether PostgREST sends it as a JSON number or a string (numeric).
struct LooseNumber: Codable, Hashable {
    func encode(to encoder: Encoder) throws { var c = encoder.singleValueContainer(); try c.encode(value) }
    let value: Double?
    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { value = nil }
        else if let d = try? c.decode(Double.self) { value = d }
        else if let s = try? c.decode(String.self) { value = Double(s) }
        else { value = nil }
    }
}

// ─── Server rows ────────────────────────────────────────────────────────────

struct PinRow: Codable {
    let unit_id: String
    let kind: String?
    let name: String?
    let area: String?
    let lat: Double?
    let lon: Double?
    let bedrooms: Int?
    let tonight_state: String?
    let tonight_fill: Double?
    let as_of: String?
    let org_id: String?

    var pin: IslandPin? {
        guard let lat, let lon, lat != 0 else { return nil }
        return IslandPin(id: unit_id, kind: PinKind(loose: kind ?? "villa"), name: name.map(IslandPlace.title) ?? "Unnamed",
                         area: IslandPlace.area(area), lat: lat, lon: lon, bedrooms: bedrooms,
                         state: PinState(loose: tonight_state), metric: tonight_fill,
                         asOf: LooseDate.parse(as_of), orgId: org_id)
    }
}

struct VenueNightRow: Codable {
    let unit_id: LooseID?
    let org_id: String?
    let venue: String
    let date: String?
    let shift: String?
    let status: String?
    let covers_fill: Double?
    let baseline_fill: Double?
    let request_only: Bool?
    let platform: String?
    let observed_at: String?

    var night: VenueNight {
        VenueNight(venue: venue, unitId: unit_id?.value, orgId: org_id, date: date, shift: shift, status: status,
                   coversFill: covers_fill, baselineFill: baseline_fill, requestOnly: request_only ?? false,
                   platform: platform, observedAt: LooseDate.parse(observed_at))
    }
}

// ─── Disk cache ─────────────────────────────────────────────────────────────

enum IslandCache {
    static var dir: URL {
        let d = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("island", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }
    static func url(_ name: String) -> URL { dir.appendingPathComponent(name + ".json") }
    static func read(_ name: String) -> (Data, Date)? {
        #if DEBUG
        // A phone that has never had the app: nothing saved is found.
        if ProcessInfo.processInfo.environment["LOFFICIEL_DEBUG_NEW_PHONE"] != nil { return nil }
        #endif
        let u = url(name)
        guard let d = try? Data(contentsOf: u),
              let at = (try? FileManager.default.attributesOfItem(atPath: u.path))?[.modificationDate] as? Date else { return nil }
        return (d, at)
    }
    static func write(_ name: String, _ data: Data) { try? data.write(to: url(name), options: .atomic) }
}

// ─── REST ───────────────────────────────────────────────────────────────────

enum IslandREST {
    /// The error domain of an answer outside 200–299; the code is the HTTP status.
    static let domain = "IslandREST"

    /// Raw GET against PostgREST with the public anon key. Returns the body bytes.
    static func get(_ path: String, query: [URLQueryItem]) async throws -> Data {
        var comps = URLComponents(url: Config.supabaseURL.appendingPathComponent("rest/v1/\(path)"), resolvingAgainstBaseURL: false)!
        comps.queryItems = query
        return try await answer(URLRequest(url: comps.url!), path) { try await Net.read($0) }
    }

    /// Calls a function. Its rows come back with the server's own times.
    /// `patience` is for a function that only reads: it is asked again like any read. Without it the call goes once.
    static func rpc<Row: Decodable>(_ name: String, _ params: some Encodable, as: Row.Type, patience: [TimeInterval]? = nil) async throws -> [Row] {
        var req = URLRequest(url: Config.supabaseURL.appendingPathComponent("rest/v1/rpc/\(name)"), timeoutInterval: 20)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONEncoder().encode(params)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { d in
            let words = try d.singleValueContainer().decode(String.self)
            guard let date = LooseDate.parse(words) else {
                throw DecodingError.dataCorrupted(.init(codingPath: d.codingPath, debugDescription: "not a time: \(words)"))
            }
            return date
        }
        return try decoder.decode([Row].self, from: await answer(req, name) {
            if let patience { return try await Net.read($0, patience: patience) }
            return try await URLSession.shared.data(for: $0)
        })
    }

    private static func answer(_ request: URLRequest, _ path: String,
                               by ask: (URLRequest) async throws -> (Data, URLResponse)) async throws -> Data {
        var req = request
        req.setValue(Config.supabaseAnonKey, forHTTPHeaderField: "apikey")
        req.setValue("Bearer \(Config.supabaseAnonKey)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, resp) = try await ask(req)
        guard let http = resp as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        guard (200..<300).contains(http.statusCode) else {
            throw NSError(domain: domain, code: http.statusCode,
                          userInfo: [NSLocalizedDescriptionKey: "\(path) answered \(http.statusCode)"])
        }
        return data
    }
}

// ─── The store ──────────────────────────────────────────────────────────────

/// Only rows in the published projection have a current villa and matching photographs.
/// Use the stable unit id for both the calendar and the model, never a place name or nearby pin.
struct VillaExterior: Decodable, Identifiable, Equatable {
    let unit_id, name: String
    let area: String?
    let bedrooms: Int?
    let model_sha256, preview_sha256: String
    let model_bytes, photos_used: Int
    let approximate: Bool
    let yaw, elevation: Float

    var id: String { unit_id }
    var usable: Bool {
        let hex = CharacterSet(charactersIn: "0123456789abcdef")
        return [model_sha256, preview_sha256].allSatisfy {
            $0.utf8.count == 64 && $0.unicodeScalars.allSatisfy(hex.contains)
        } && model_bytes > 0 && photos_used >= 2 && yaw.isFinite && elevation.isFinite
    }
    private var directory: URL {
        Config.supabaseURL.appendingPathComponent("storage/v1/object/public/concierge-media/villas/models")
    }
    var modelURL: URL { directory.appendingPathComponent(model_sha256 + ".usdz") }
    var previewURL: URL { directory.appendingPathComponent(preview_sha256 + ".webp") }
    var fileSize: String { ByteCountFormatter.string(fromByteCount: Int64(model_bytes), countStyle: .file) }

    func pin(in pins: [IslandPin]) -> IslandPin {
        if let pin = pins.first(where: { $0.kind == .villa && $0.id == id }) { return pin }
        // A villa can have no coordinates. Load its nights directly, as for a calendar result.
        return IslandPin(id: id, kind: .villa, name: name, area: area, lat: 0, lon: 0,
                         bedrooms: bedrooms, state: .unknown, metric: nil, asOf: nil, orgId: nil)
    }
}

@MainActor
@Observable
final class IslandLive {
    static let shared = IslandLive()

    private(set) var pins: [IslandPin] = []
    private(set) var venues: [VenueNight] = []
    /// Last reported positions with no subsequent fix away. A silent vessel may have moved.
    private(set) var vessels: [IslandVessel] = []
    private(set) var villaModels: [VillaExterior] = []
    private(set) var villaNights: [VillaNights] = []
    private(set) var villaPrices: [VillaPrice] = []
    private(set) var cars: [IslandCar] = []
    /// Picture and guests by villa, for lists.
    private(set) var villaFaces: [String: VillaFace] = [:]
    private(set) var places: [IslandPlace] = []
    /// When each set was last fetched from the server (nil = never this launch).
    private(set) var fetchedAt: [String: Date] = [:]
    /// Which sets failed on the last attempt, with a plain reason.
    private(set) var failures: [String: String] = [:]
    /// Measured timings (ms) for the proof report.
    private(set) var timings: [String: Int] = [:]

    /// The three lists `places` joins, each with its shipped copy. They are read apart, so one
    /// that can't be read keeps what it had and takes nothing from the others.
    private static let placeLists = [IslandEndpoint.places: "IslandPlaces",
                                     IslandEndpoint.beaches: "IslandBeaches",
                                     IslandEndpoint.services: "IslandServices"]
    private var placeRows: [String: [IslandPlace]] = [:]

    private init() {
        placeRows = Self.placeLists.reduce(into: [:]) { $0[$1.key] = Self.savedPlaces($1.key, shipped: $1.value) }
        joinPlaces()
    }

    private func joinPlaces() { places = placeRows.keys.sorted().flatMap { placeRows[$0] ?? [] } }

    /// The last good answer, or the copy shipped with the app on a first launch.
    private static func savedPlaces(_ list: String, shipped: String) -> [IslandPlace] {
        if let (d, _) = IslandCache.read(list),
           let rows = try? JSONDecoder().decode([IslandPlace].self, from: d), !rows.isEmpty { return rows }
        guard let url = Bundle.main.url(forResource: shipped, withExtension: "json"),
              let d = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([IslandPlace].self, from: d)) ?? []
    }

    func refreshPlaces() async {
        async let a: Void = refreshPlaces(IslandEndpoint.places)
        async let b: Void = refreshPlaces(IslandEndpoint.beaches)
        async let c: Void = refreshPlaces(IslandEndpoint.services)
        async let d: Void = Shelves.shared.refresh()
        _ = await (a, b, c, d)
    }

    /// Every column, because the server refuses a request that names one it doesn't have yet.
    private func refreshPlaces(_ list: String) async {
        if let rows = await fetch(list, list, [
            .init(name: "select", value: "*"),
            .init(name: "order", value: "place_id.asc"),
            .init(name: "limit", value: "1000")], as: IslandPlace.self), !rows.isEmpty, rows != placeRows[list] {
            placeRows[list] = rows
            joinPlaces()
        }
    }

    /// Instant: whatever the last good answer was.
    func loadCached() {
        let t0 = Date()
        if let (d, at) = IslandCache.read("pins"), let rows = try? JSONDecoder().decode([PinRow].self, from: d) {
            pins = rows.compactMap(\.pin); fetchedAt["pins.cache"] = at
        }
        if let (d, _) = IslandCache.read("venues"), let rows = try? JSONDecoder().decode([VenueNightRow].self, from: d) {
            venues = rows.map(\.night)
        }
        timings["cache_ms"] = Int(Date().timeIntervalSince(t0) * 1000)
    }

    /// The counts on Explore the island and the kinds on the map: what the phone holds at once, then the
    /// server's when that is over half an hour old. The reading outlives the screen that asked for it, so a
    /// guest who goes straight on to the map still finds its villas.
    func refreshCounts() async {
        if pins.isEmpty { loadCached() }
        loadSavedVessels()
        loadSavedVillaNights()
        loadSavedCars()
        let reading = counting ?? Task { await readCounts(); counting = nil }
        counting = reading
        await reading.value
    }
    @ObservationIgnored private var counting: Task<Void, Never>?

    private func readCounts() async {
        func due(_ name: String) -> Bool { fetchedAt[name].map { Date.now.timeIntervalSince($0) > 1800 } ?? true }
        let tables = due("venues"), places = due("pins"), hulls = due("vessels"), nights = due("villa_nights"), rentals = due("cars")
        async let a: Void = tables ? refreshVenues() : ()
        async let b: Void = places ? refreshPins() : ()
        async let c: Void = hulls ? refreshVessels() : ()
        async let d: Void = nights ? refreshVillaNights() : ()
        async let e: Void = rentals ? refreshCars() : ()
        _ = await (a, b, c, d, e)
    }

    /// The saved weeks first. A list drops the ones that are over.
    func loadSavedCars() {
        guard cars.isEmpty, let (d, _) = IslandCache.read("cars"), let rows = try? JSONDecoder().decode([IslandCar].self, from: d) else { return }
        cars = rows
    }

    /// An empty answer counts: a car nobody has read for three days is no longer offered.
    func refreshCars() async {
        if let rows = await fetch("cars", IslandEndpoint.cars, [
            .init(name: "select", value: "*"),
            .init(name: "order", value: "unit_id.asc"),
            .init(name: "limit", value: "500")], as: IslandCar.self), rows != cars { cars = rows }
    }

    private func fetch<Row: Decodable>(_ name: String, _ path: String, _ q: [URLQueryItem], as: Row.Type) async -> [Row]? {
        let t0 = Date()
        do {
            let data = try await IslandREST.get(path, query: q)
            let rows = try JSONDecoder().decode([Row].self, from: data)
            IslandCache.write(name, data)
            fetchedAt[name] = .now
            failures[name] = nil
            timings["\(name)_ms"] = Int(Date().timeIntervalSince(t0) * 1000)
            return rows
        } catch {
            let code = (error as NSError).code
            failures[name] = code == 404 ? "Not published yet." : "Couldn't reach the island just now."
            Diagnostics.degraded(name, subject: path, error)
            return nil
        }
    }

    func refreshPins() async {
        if let rows = await fetch("pins", IslandEndpoint.pins, [
            .init(name: "select", value: "unit_id,kind,name,area,lat,lon,bedrooms,tonight_state,tonight_fill,as_of,org_id"),
            .init(name: "limit", value: "5000")], as: PinRow.self) {
            let fresh = rows.compactMap(\.pin)
            if fresh != pins { pins = fresh }
        }
    }

    /// Positions carry their own time, so a saved row is never passed off as fresh.
    func loadSavedVessels() {
        guard vessels.isEmpty, let (d, _) = IslandCache.read("vessels"),
              let rows = try? JSONDecoder().decode([IslandVessel].self, from: d) else { return }
        vessels = rows.filter { !$0.pastVisit }
    }

    /// Recheck eligibility on entry. The USDZ cache is never a directory of active models.
    func refreshVillaModels() async {
        do {
            let bytes = try await IslandREST.get(IslandEndpoint.villaModels, query: [
                .init(name: "select", value: "unit_id,name,area,bedrooms,approximate,model_sha256,model_bytes,preview_sha256,photos_used,yaw,elevation"),
                .init(name: "order", value: "name.asc")
            ])
            let rows = try JSONDecoder().decode([VillaExterior].self, from: bytes).filter(\.usable)
            if !Task.isCancelled && villaModels != rows { villaModels = rows }
        } catch {
            if !Task.isCancelled {
                villaModels = []
                Diagnostics.degraded("villa models", subject: IslandEndpoint.villaModels, error)
            }
        }
    }

    /// The saved nights first; a list drops the ones that have passed.
    func loadSavedVillaNights() {
        if villaNights.isEmpty, let (d, _) = IslandCache.read("villa_nights"),
           let rows = try? JSONDecoder().decode([VillaNights].self, from: d) { villaNights = rows }
        if villaFaces.isEmpty, let (d, _) = IslandCache.read("villa_faces"),
           let rows = try? JSONDecoder().decode([VillaFace].self, from: d) { keep(rows) }
        if villaPrices.isEmpty, let (d, _) = IslandCache.read("villa_prices"),
           let rows = try? JSONDecoder().decode([VillaPrice].self, from: d) { villaPrices = rows }
    }

    private func keep(_ rows: [VillaFace]) {
        let faces = Dictionary(rows.map { ($0.unit_id, $0) }, uniquingKeysWith: { a, _ in a })
        if faces != villaFaces { villaFaces = faces }
    }

    func refreshVillaNights() async {
        loadSavedVillaNights()
        async let nights = fetch("villa_nights", IslandEndpoint.villaNights, [
            .init(name: "select", value: "unit_id,nights,nights_from,read_at"),
            .init(name: "order", value: "unit_id.asc"),
            .init(name: "limit", value: "1000")], as: VillaNights.self)
        async let faces = fetch("villa_faces", IslandEndpoint.listing, [
            .init(name: "select", value: "unit_id,guests,photo_thumb"),
            .init(name: "limit", value: "1000")], as: VillaFace.self)
        async let prices = fetch("villa_prices", IslandEndpoint.villaPrices, [
            .init(name: "select", value: "unit_id,currency,agencies,read_on"),
            .init(name: "order", value: "unit_id.asc"),
            .init(name: "limit", value: "1000")], as: VillaPrice.self)
        if let rows = await nights, !rows.isEmpty, rows != villaNights { villaNights = rows }
        if let rows = await faces { keep(rows) }
        if let rows = await prices, rows != villaPrices { villaPrices = rows }
    }

    func refreshVessels() async {
        #if DEBUG
        // Keeps the saved rows, to look at the map with a harbour we chose.
        if ProcessInfo.processInfo.environment["LOFFICIEL_DEBUG_SAVED_YACHTS"] != nil { return }
        #endif
        // Decode the guest projection. Its time and antenna fields are
        // optional so this also reads earlier views and saved editions.
        if let rows = await fetch("vessels", IslandEndpoint.vessels, [
            .init(name: "select", value: "*"),
            .init(name: "presence", value: "neq.left"),
            .init(name: "order", value: "length_m.asc"),
            .init(name: "limit", value: "1000")], as: IslandVessel.self) {
            let current = rows.filter { !$0.pastVisit }
            if current != vessels { vessels = current }
        }
    }

    /// One yacht, also after she has left: a friend's link can be older than her visit.
    func vessel(_ id: IslandVessel.ID) async -> IslandVessel? {
        loadSavedVessels()
        if !vessels.contains(where: { $0.id == id }) { await refreshVessels() }
        if let here = vessels.first(where: { $0.id == id }) { return here }
        return await fetch("vessel", IslandEndpoint.vessels, [
            .init(name: "select", value: IslandVessel.columns),
            .init(name: "vessel_id", value: "eq." + id),
            .init(name: "limit", value: "1")], as: IslandVessel.self)?.first
    }

    func refreshVenues() async {
        let today = LooseDate.dayString(Date().addingTimeInterval(-4 * 3600)) // island time is UTC−4
        if let rows = await fetch("venues", IslandEndpoint.venueNight, [
            .init(name: "select", value: "unit_id,org_id,date,shift,venue,request_only,status,observed_at"),
            .init(name: "date", value: "eq.\(today)"),
            .init(name: "limit", value: "500")], as: VenueNightRow.self) {
            venues = rows.map(\.night)
        }
    }

    /// Tonight's readings that say something. Lunch is over at 15:00.
    func tables(_ now: Date) -> [VenueNight] {
        let lunchOver = IslandDay.calendar.component(.hour, from: now) >= 15
        return venues.filter { $0.isTonight(now) && $0.table != nil && !(lunchOver && $0.meal == "Lunch") }
    }

    // ─── Dossier reads ──────────────────────────────────────────────────────

    struct NightRow: Codable { let unit_id: String; let night: String; let state: String?; let calendars: Int?; let as_of: String? }
    struct RateRow: Decodable {
        let unit_id: String; let agency: String?; let rate: LooseNumber?; let currency: String?
        let rate_unit: String?; let rate_per_night: LooseNumber?; let bedrooms: Int?
        let season_label: String?; let season_start: String?; let season_end: String?
        let source_url: String?; let observed_at: String?; let min_nights: Int?; let host: String?

        // The bedroom count is sometimes only present in the agency's season label.
        private static let roomLabel = try? NSRegularExpression(
            pattern: #"\b([1-9]\d?)\s*(?:brs?|bed(?:room)?s?|ch(?:ambres?)?\.?)(?![a-z])"#, options: .caseInsensitive)
        var roomCount: Int? {
            if let bedrooms, bedrooms > 0 { return bedrooms }
            guard let label = season_label, let regex = Self.roomLabel else { return nil }
            let matches = regex.matches(in: label, range: NSRange(label.startIndex..., in: label))
            guard matches.count == 1, let match = matches.first, let digits = Range(match.range(at: 1), in: label) else { return nil }
            let before = String(label[..<digits.lowerBound])
            if before.range(of: #"\b\d{1,2}\s*(?:[&/,\-–]|to|or|à)\s*$"#,
                            options: [.regularExpression, .caseInsensitive]) != nil { return nil }
            return Int(label[digits])
        }

        func covers(_ night: String) -> Bool {
            guard let start = season_start, let end = season_end else { return false }
            return start <= night && night <= end
        }
    }
    struct ListingRow: Codable {
        let unit_id: String; let name: String?; let area: String?; let bedrooms: Int?; let guests: Int?
        let lead_image: String?; let lead_image_source: String?; let listed_by: [String]?; let org_id: String?
        let photos: [String]?
    }

    func nights(unit: String) async throws -> [NightRow] {
        let today = LooseDate.dayString(Date().addingTimeInterval(-4 * 3600))
        let data = try await IslandREST.get(IslandEndpoint.nights, query: [
            .init(name: "select", value: "unit_id,night,state,calendars,as_of"),
            .init(name: "unit_id", value: "eq.\(unit)"),
            .init(name: "night", value: "gte.\(today)"),
            .init(name: "order", value: "night.asc"),
            .init(name: "limit", value: "90")])
        return try JSONDecoder().decode([NightRow].self, from: data)
    }
    func rates(unit: String) async throws -> [RateRow] {
        let data = try await IslandREST.get(IslandEndpoint.rates, query: [
            .init(name: "select", value: "*"),
            .init(name: "unit_id", value: "eq.\(unit)"),
            .init(name: "order", value: "season_start.asc.nullslast"),
            .init(name: "limit", value: "1000")])
        return try JSONDecoder().decode([RateRow].self, from: data)
    }
    func listing(unit: String) async throws -> ListingRow? {
        let data = try await IslandREST.get(IslandEndpoint.listing, query: [
            .init(name: "select", value: "*"),
            .init(name: "unit_id", value: "eq.\(unit)"),
            .init(name: "limit", value: "1")])
        return try JSONDecoder().decode([ListingRow].self, from: data).first
    }
}
