// VehicleImageLoader.swift — one place the vehicle profile reads `vehicle_images` rows from.
//
// The profile used to build the same select (and gate) in six places, and re-ran the hero,
// cover and bookend reads whenever their task re-fired (a header reload changes the cover URL
// key; a sheet or the same profile reopened read everything again). Every read here shares the
// column list and the gallery gate (`VehicleGalleryImage.eligible`), and the single-shot reads
// (hero candidates, cover, primary, a bookend by id, a capture day) go through a short-lived,
// in-flight-coalescing cache: two sections asking for the same rows at once make one request.
// The paged gallery keeps its own read (it carries the exact count and paging), using the same
// columns. Rows are identical to before; only duplicate requests are gone.

import Foundation
import Supabase

/// Main-actor cache of async results by key: concurrent requests for one key share one fetch,
/// a success is reused for `ttl`, a failure is not kept. Generic so it is unit-testable.
@MainActor
final class CoalescingCache<Value> {
    private struct Entry { let value: Value; let at: Date }
    private var values: [String: Entry] = [:]
    private var inFlight: [String: Task<Value, Error>] = [:]
    let ttl: TimeInterval
    let limit: Int
    private let now: () -> Date

    init(ttl: TimeInterval, limit: Int = 64, now: @escaping () -> Date = Date.init) {
        self.ttl = ttl; self.limit = limit; self.now = now
    }

    func value(_ key: String, fetch: @escaping () async throws -> Value) async throws -> Value {
        if let e = values[key], now().timeIntervalSince(e.at) < ttl { return e.value }
        if let task = inFlight[key] { return try await task.value }
        let task = Task { try await fetch() }
        inFlight[key] = task
        defer { inFlight[key] = nil }
        let v = try await task.value
        if values.count >= limit { values.removeAll(keepingCapacity: true) }
        values[key] = Entry(value: v, at: now())
        return v
    }

    /// Drop cached values whose key starts with `prefix` (e.g. one vehicle), or all.
    func invalidate(prefix: String? = nil) {
        guard let prefix else { values.removeAll(); return }
        values = values.filter { !$0.key.hasPrefix(prefix) }
    }

    var cachedKeys: Set<String> { Set(values.keys) }
}

@MainActor
enum VehicleImageLoader {
    private static let publicColumns = "id,image_url,thumbnail_url,is_primary,taken_at,labels,ai_processing_status,is_document,image_category,created_at,vision_gate_agent_reasoning,source"

    // Mirror vehicleImageColumns.ts: anon cannot form the table's whole-row
    // gallery predicate or select private EXIF, so it reads the existing view.
    static func source(signedIn: Bool) -> String { signedIn ? "vehicle_images" : "vehicle_images_public" }
    static func columns(signedIn: Bool) -> String {
        publicColumns + (signedIn ? ",photo_imported_at:exif_data->>imported_at,photo_listing_url:exif_data->>source_url" : "")
    }
    static var source: String { source(signedIn: SupabaseService.currentUserId != nil) }
    static var columns: String { columns(signedIn: SupabaseService.currentUserId != nil) }

    static let cache = CoalescingCache<[VehicleGalleryImage]>(ttl: 60)

    static func key(_ vehicleId: String, _ parts: String...) -> String { ([vehicleId] + parts).joined(separator: "|") }

    private static func rows(_ key: String,
                             _ build: @escaping () -> PostgrestTransformBuilder) async throws -> [VehicleGalleryImage] {
        let viewer = SupabaseService.currentUserId
        let scopedKey = key + "|viewer:" + (viewer ?? "visitor")
        let rows = try await cache.value(scopedKey) {
            guard SupabaseService.currentUserId == viewer else { throw CancellationError() }
            let rows: [VehicleGalleryImage] = try await build().execute().value
            guard SupabaseService.currentUserId == viewer else { throw CancellationError() }
            return rows
        }
        guard SupabaseService.currentUserId == viewer else { throw CancellationError() }
        return rows
    }

    private static func gated() -> PostgrestFilterBuilder {
        VehicleGalleryImage.eligible(SupabaseService.client.from(source).select(columns))
    }

    /// A bounded preview in the vehicle gallery's capture order and visibility.
    static func galleryPreview(vehicleId: String, limit: Int) async throws -> [VehicleGalleryImage] {
        let viewer = SupabaseService.currentUserId
        let photos: [VehicleGalleryImage] = try await gated()
            .eq("vehicle_id", value: vehicleId)
            .order("taken_at", ascending: false, nullsFirst: false)
            .order("id", ascending: false)
            .limit(limit).execute().value
        guard !Task.isCancelled, SupabaseService.currentUserId == viewer else { throw CancellationError() }
        return photos
    }

    /// The exterior_body lead-image candidates, newest first (up to 200).
    static func heroCandidates(vehicleId: String) async throws -> [VehicleGalleryImage] {
        try await rows(key(vehicleId, "hero")) {
            gated().eq("vehicle_id", value: vehicleId).eq("image_category", value: "exterior_body")
                .order("taken_at", ascending: false, nullsFirst: false).limit(200)
        }
    }

    /// The gallery row carrying the record's cover URL (0 or 1 rows).
    static func cover(vehicleId: String, url: String) async throws -> [VehicleGalleryImage] {
        try await rows(key(vehicleId, "cover", url)) {
            gated().eq("vehicle_id", value: vehicleId).eq("image_url", value: url).limit(1)
        }
    }

    /// The explicitly selected (is_primary) gallery row (0 or 1 rows).
    static func primary(vehicleId: String) async throws -> [VehicleGalleryImage] {
        try await rows(key(vehicleId, "primary")) {
            gated().eq("vehicle_id", value: vehicleId).eq("is_primary", value: true).limit(1)
        }
    }

    /// One row by id, through the same gate (0 or 1 rows).
    static func image(id: UUID) async throws -> [VehicleGalleryImage] {
        let idString = id.uuidString.lowercased()
        return try await rows(key("image", idString)) { gated().eq("id", value: idString).limit(1) }
    }

    /// The signed-in person's own photos. Not the gallery's gate: that is the visitors' test, and it holds back every photo
    /// not on a car yet. One that isn't theirs, is sensitive or was superseded is absent.
    private static func own<Row: Decodable & Sendable>(_ columns: String, _ ask: (PostgrestFilterBuilder) -> PostgrestTransformBuilder) async throws -> [Row] {
        guard let viewer = SupabaseService.currentUserId else { throw CancellationError() }
        let rows: [Row] = try await ask(SupabaseService.client.from("vehicle_images").select(columns)
            .eq("user_id", value: viewer.lowercased())
            .not("is_sensitive", operator: .is, value: "true")
            .not("is_superseded", operator: .is, value: "true")).execute().value
        guard !Task.isCancelled, SupabaseService.currentUserId == viewer else { throw CancellationError() }
        return rows
    }

    /// Those with these ids, in no set order.
    static func own(ids: [UUID]) async throws -> [VehicleGalleryImage] {
        guard !ids.isEmpty else { return [] }
        return try await own(columns(signedIn: true)) { $0.in("id", values: ids.map { $0.uuidString.lowercased() }) }
    }

    /// The most photos one day's sheet holds: as many as the API returns at a time.
    static let most = 1000

    /// Those of some hours, oldest first: on these records of a car, or wherever they are filed. Seconds since 1970.
    static func own(on cars: [String]?, from: Int, to: Int) async throws -> [VehicleGalleryImage] {
        try await CareerReader.soon { try await own(columns(signedIn: true) + ",vehicle_id,duplicate_of") { hours($0, cars, from, to).range(from: 0, to: most - 1) } }
    }

    /// When and on which car those were taken, all of them: what a list of days counts by.
    static func ownTimes(on cars: [String], from: Int, to: Int) async throws -> [CareerShotWire] {
        var rows: [CareerShotWire] = []
        while true {
            let start = rows.count
            let page: [CareerShotWire] = try await CareerReader.soon {
                try await own("id,taken_at,vehicle_id,duplicate_of") { hours($0, cars, from, to).range(from: start, to: start + most - 1) }
            }
            rows += page
            if page.count < most { return rows }
        }
    }

    private static func hours(_ photos: PostgrestFilterBuilder, _ cars: [String]?, _ from: Int, _ to: Int) -> PostgrestTransformBuilder {
        let range = [from, to + 1].map { Date(timeIntervalSince1970: TimeInterval($0)).ISO8601Format() }
        var asked = photos.gte("taken_at", value: range[0]).lt("taken_at", value: range[1])
        if let cars { asked = asked.in("vehicle_id", values: cars) }
        return asked.order("taken_at", ascending: true).order("id", ascending: true)
    }

    /// A source photo must still belong to this vehicle and pass the current viewer's gallery gate.
    /// Do not use the short-lived gallery cache here: a withdrawn or moved source needs a fresh read.
    static func currentSourceImage(id: UUID, vehicleId: String) async throws -> VehicleGalleryImage? {
        let viewer = SupabaseService.currentUserId
        let sourceName = source(signedIn: viewer != nil)
        let selectedColumns = columns(signedIn: viewer != nil)
        let rows: [VehicleGalleryImage] = try await VehicleGalleryImage.eligible(
            SupabaseService.client.from(sourceName).select(selectedColumns)
        )
        .eq("vehicle_id", value: vehicleId)
        .eq("id", value: id.uuidString.lowercased())
        .limit(1).execute().value
        guard !Task.isCancelled, SupabaseService.currentUserId == viewer else { throw CancellationError() }
        return rows.first
    }

    /// One capture day's frames, oldest first (up to 200). `from`/`to` are yyyy-MM-dd.
    static func day(vehicleId: String, from: String, to: String) async throws -> [VehicleGalleryImage] {
        try await rows(key(vehicleId, "day", from)) {
            gated().eq("vehicle_id", value: vehicleId).gte("taken_at", value: from).lt("taken_at", value: to)
                .order("taken_at", ascending: true).limit(200)
        }
    }

    /// Forget one vehicle's cached rows (pull-to-refresh, after an owner edit).
    static func invalidate(vehicleId: String) {
        cache.invalidate(prefix: vehicleId + "|")
        cache.invalidate(prefix: "image|")
    }
}
