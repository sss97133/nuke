// CaptureIngestStore.swift — feeds the live ingest status bar.
//
// Seeds from the table (rows created since the session started), then follows Realtime
// postgres_changes on public.capture_upload_status filtered to the signed-in user. Column names and
// decoding live in CaptureIngestStatus.swift. Read-only: nothing here writes to the database.
//
// (The capture_session_summary RPC returns totals, not per-photo rows, so the list seeds from the table.)
// If the table or the Realtime publication is missing, every call fails quietly: the rows
// stay empty and the bar stays hidden. Do not log request errors here. They can include account or image identifiers.

import Foundation
import Supabase

@MainActor
final class CaptureIngestStore: ObservableObject {
    @Published private(set) var rows: [CaptureUploadRow] = []
    @Published private(set) var vehicleNames: [String: String] = [:]
    /// The rows' photos, resolved from vehicle_images by the row's own key, keyed by
    /// lowercased image id. A row with no entry here has no photo on file yet.
    @Published private(set) var photos: [String: VehicleGalleryImage] = [:]

    /// Photos older than this belong to an earlier session. "Clear" moves it to now.
    private(set) var since: Date = Date().addingTimeInterval(-CaptureIngestStore.sessionWindow)
    static let sessionWindow: TimeInterval = 6 * 3600
    static let seedLimit = 200

    private var userId: String?
    private var lookedUp: Set<String> = []
    private var lookedUpPhotos: Set<String> = []

    @Published private(set) var recentUnavailable = false
    @Published private(set) var recentPhotosUnavailable = false
    @Published private(set) var loadingRecent = false
    @Published private(set) var deliveries = CaptureDeliveryReviews()
    private let client: SupabaseClient
    private let currentUser: () -> String?

    init(client: SupabaseClient = SupabaseService.client,
         currentUser: @escaping () -> String? = { SupabaseService.currentUserId }) {
        self.client = client
        self.currentUser = currentUser
    }

    // A separate store for the on-demand sheet. Historical rows never restart the Live Activity.
    func loadRecent(account: String, current: () -> Bool) async {
        guard !loadingRecent else { return }
        loadingRecent = true
        resetRows()
        func valid() -> Bool { current() && !Task.isCancelled && currentUser() == account && userId == account }
        defer {
            if !valid() { resetRows(); recentUnavailable = true }
            loadingRecent = false
        }
        guard currentUser() == account, current(), let owner = UUID(uuidString: account) else {
            recentUnavailable = true
            return
        }
        userId = account
        since = Date().addingTimeInterval(-7 * 86400)
        recentUnavailable = false
        await seed(recent: true)
        guard valid(), !rows.isEmpty else { return }
        let result = await CaptureDeliveryReviews.read(rows: rows, account: owner, current: valid) { ids in
            try await CaptureLedgerReporter.deliveries(ids, client: self.client)
        }
        guard valid() else { return }
        deliveries = result
        await lookUpVehicleNames(includeMatches: false)
        guard valid() else { return }
        await lookUpPhotos(recent: true)
    }

    var summary: CaptureIngestSummary { CaptureIngestSummary(rows: rows, names: vehicleNames) }
    var isHidden: Bool { rows.isEmpty }

    private func resetRows() {
        rows = []
        deliveries = CaptureDeliveryReviews()
        recentPhotosUnavailable = false
        vehicleNames = [:]
        photos = [:]
        lookedUp = []
        lookedUpPhotos = []
    }

    /// Hide everything shot so far; the bar returns when the next photo arrives.
    func clear() {
        since = Date()
        rows = []
    }

    /// Runs until the calling task is cancelled (sign-out, account change, view gone).
    func run(userId: String) async {
        if self.userId != userId { resetRows() }
        self.userId = userId
        if rows.isEmpty { since = Date().addingTimeInterval(-Self.sessionWindow) }
        await seed()
        let channel = SupabaseService.client.channel("capture-ingest-\(userId)")
        let stream = channel.postgresChange(AnyAction.self, schema: "public",
                                            table: CaptureColumns.table,
                                            filter: "\(CaptureColumns.userId)=eq.\(userId)")
        await channel.subscribe()
        for await action in stream {
            if Task.isCancelled || self.userId != userId || SupabaseService.currentUserId != userId { break }
            apply(action)
        }
        await SupabaseService.client.removeChannel(channel)
    }

    /// Re-read after the app returns to the foreground (postgres_changes has no replay).
    func refresh() async { await seed() }

    // MARK: Seeding

    private func seed(recent: Bool = false) async {
        guard let userId else { return }
        let sinceISO = CaptureParse.isoString(since)
        var fetched: [CaptureUploadRow]?
        do {
            let response = try await client
                .from(CaptureColumns.table).select()
                .eq(CaptureColumns.userId, value: userId)
                .gte(CaptureColumns.createdAt, value: sinceISO)
                .order(recent ? CaptureColumns.createdAt : CaptureColumns.updatedAt, ascending: false)
                .limit(Self.seedLimit)
                .execute()
            fetched = recent ? CaptureDeliveryReviews.deliveries(response.data, account: userId)
                             : CaptureUploadRow.parseList(response.data)
        } catch {
            fetched = nil
        }
        guard !Task.isCancelled, self.userId == userId, currentUser() == userId else { return }
        guard let fetched else {
            if recent { recentUnavailable = true }
            return
        }
        if recent {
            // The query is ordered by arrival. A classification or review update
            // should not move an older delivery ahead of a newer receipt.
            rows = fetched
            return  // Resolve the ledger before requesting any names or photo URLs.
        }
        for row in fetched { merge(row) }
        await lookUpVehicleNames()
        await lookUpPhotos()
    }

    // MARK: Realtime

    private func apply(_ action: AnyAction) {
        switch action {
        case .insert(let a): applyRecord(a.record)
        case .update(let a): applyRecord(a.record)
        case .delete(let a):
            let old = Self.foundation(a.oldRecord)
            if let id = CaptureParse.string(CaptureParse.first(CaptureColumns.rowId, in: old)) {
                rows.removeAll { $0.id == id }
            }
        }
    }

    private func applyRecord(_ record: [String: AnyJSON]) {
        guard let row = CaptureUploadRow(json: Self.foundation(record)) else { return }
        merge(row)
        Task { await lookUpVehicleNames() }
        Task { await lookUpPhotos() }
    }

    /// AnyJSON → loose Foundation objects, so the tolerant reader in CaptureIngestStatus.swift sees it.
    private static func foundation(_ record: [String: AnyJSON]) -> [String: Any] {
        guard let data = try? JSONEncoder().encode(record),
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return [:] }
        return object
    }

    /// Newest write wins; rows from before this session are ignored.
    private func merge(_ row: CaptureUploadRow) {
        if let t = row.createdAt ?? row.updatedAt, t < since { return }
        if let i = rows.firstIndex(where: { $0.id == row.id }) {
            if let old = rows[i].updatedAt, let new = row.updatedAt, new < old { return }
            rows[i] = row
        } else {
            rows.append(row)
        }
        rows.sort { ($0.updatedAt ?? .distantPast) > ($1.updatedAt ?? .distantPast) }
    }

    // MARK: Vehicle names

    /// One quiet lookup per vehicle id, for rows that carry no name of their own.
    private func lookUpVehicleNames(includeMatches: Bool = true) async {
        // Names for the vehicles photos are on, and for ones the engine only matched so far.
        let ids = Set(rows.flatMap { row -> [String] in
            if !includeMatches {
                guard let id = deliveries.vehicleID(for: row) else { return [] }
                return [id.uuidString.lowercased()]
            }
            return [row.vehicleName == nil ? row.vehicleId : nil, row.stepDetail.matchVehicleId].compactMap { $0 }
        })
            .subtracting(lookedUp).subtracting(vehicleNames.keys)
        guard !ids.isEmpty else { return }
        let account = userId
        lookedUp.formUnion(ids)
        do {
            let keys = Array(ids)
            let batchSize = includeMatches ? keys.count : 50
            for start in stride(from: 0, to: keys.count, by: batchSize) {
                guard !Task.isCancelled, account == userId, account == currentUser() else { return }
                let response = try await client
                    .from("vehicles").select("id,year,make,model")
                    .in("id", values: Array(keys.dropFirst(start).prefix(batchSize)))
                    .execute()
                guard !Task.isCancelled, account == userId, account == currentUser() else { return }
                guard let list = (try? JSONSerialization.jsonObject(with: response.data)) as? [[String: Any]] else { return }
                for v in list {
                    if let id = CaptureParse.string(v["id"]), let title = CaptureParse.vehicleTitle(v) { vehicleNames[id] = title }
                }
            }
        } catch {
            // Keep the receipt even when its vehicle name is unavailable.
        }
    }

    // MARK: Photos

    /// The photo behind a row, once it is on file; nil while only the status row exists.
    func photo(for row: CaptureUploadRow) -> VehicleGalleryImage? {
        row.hasOriginal ? photos[row.id.lowercased()] : nil
    }

    /// One quiet lookup per photo id, so a row can show its photo and open it full-screen.
    /// Reads vehicle_images by the status row's own key (image_id IS vehicle_images.id).
    /// The public-gallery eligibility predicate does not apply here: this is the owner's own
    /// upload, still in motion — exactly the photos that predicate would exclude — and the
    /// row policy on vehicle_images is the gate.
    private func lookUpPhotos(recent: Bool = false) async {
        let ids = Set(rows.filter { recent ? deliveries.permitsPhoto($0) : $0.hasOriginal }
            .map { $0.id.lowercased() }).subtracting(lookedUpPhotos).subtracting(photos.keys)
        guard !ids.isEmpty else { return }
        lookedUpPhotos.formUnion(ids)
        do {
            guard let account = userId else { return }
            // Keep each request below URL length limits even for the full seed window.
            let keys = Array(ids)
            for start in stride(from: 0, to: keys.count, by: 60) {
                guard !Task.isCancelled, account == userId, account == currentUser() else { return }
                let batch = Array(keys[start..<min(start + 60, keys.count)])
                let fetched: [VehicleGalleryImage] = try await client
                    .from("vehicle_images")
                    .select("id,image_url,thumbnail_url,is_primary,taken_at,labels,ai_processing_status,image_category,created_at,vision_gate_agent_reasoning")
                    .eq("user_id", value: account)
                    .or("is_superseded.is.null,is_superseded.eq.false")
                    .in("id", values: batch)
                    .execute().value
                guard !Task.isCancelled, account == userId, account == currentUser() else { return }
                for photo in fetched where CaptureParse.string(photo.image_url) != nil &&
                    (!recent || batch.contains(photo.id.uuidString.lowercased())) {
                    photos[photo.id.uuidString.lowercased()] = photo
                }
            }
        } catch {
            lookedUpPhotos.subtract(ids)
            if recent { recentPhotosUnavailable = true }
        }
    }
}
