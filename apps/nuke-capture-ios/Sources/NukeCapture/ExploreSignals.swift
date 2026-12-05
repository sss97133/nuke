// ExploreSignals.swift — what a person does with Explore cards, kept on the phone as a local log.
//
// One local record per line. The upload account is fixed at the interaction; signed-out, disabled
// and older ownerless records stay on this phone. Only a batch for the current account can reach
// record_my_research_signals, which also checks the authenticated account at admission.

import Foundation
import Supabase

/// One signal. Field names are the wire names (snake_case) so a line in the file is the row the RPC takes.
struct ExploreSignalEvent: Codable, Equatable {
    enum Kind: String, Codable, Equatable {
        case impression, dwell, page, photo, press, choice, follow, share
        /// A Browse tuning change; `tuned` names the filters that changed, never their values.
        case tune
        case openListing = "open_listing"
        case openProfile = "open_profile"
        case commentOpen = "comment_open"
        case zonePanelOpen = "zone_panel_open"
    }
    enum Choice: String, Codable, Equatable { case more, less, hide }

    let id: String
    /// ISO 8601, UTC.
    let at: String
    let sessionId: String
    /// The card's id in the feed ("ask:…" / "live:…").
    let itemId: String
    let vehicleId: String?
    let source: String
    let kind: Kind
    /// "photos", "location", "analytics" or "listing" (ExplorePageKind raw values).
    var pageKind: String? = nil
    var pageIndex: Int? = nil
    var photoIndex: Int? = nil
    var dwellMs: Int? = nil
    var choice: Choice? = nil
    /// The card's index in the feed when the event was made.
    var position: Int? = nil
    /// For kind "tune": comma-separated filter names (place, radius, era, make, price).
    var tuned: String? = nil
    var frameKey: String? = nil
    var zoneKey: String? = nil
    var datumKey: String? = nil

    private enum CodingKeys: String, CodingKey {
        case id, at, source, kind, choice, position, tuned
        case sessionId = "session_id"
        case itemId = "item_id"
        case vehicleId = "vehicle_id"
        case pageKind = "page_kind"
        case pageIndex = "page_index"
        case photoIndex = "photo_index"
        case dwellMs = "dwell_ms"
        case frameKey = "frame_key"
        case zoneKey = "zone_key"
        case datumKey = "datum_key"
    }

    /// A new event stamped now, in this launch's session.
    static func make(_ kind: Kind, item: ExploreFeedItem, position: Int? = nil, now: Date = Date()) -> ExploreSignalEvent {
        ExploreSignalEvent(id: UUID().uuidString.lowercased(), at: now.formatted(.iso8601),
                           sessionId: ExploreSignalLog.sessionID, itemId: item.id,
                           vehicleId: item.vehicleId?.uuidString.lowercased(), source: item.source,
                           kind: kind, position: position)
    }

    /// The control has opened its inline panel. A production panel may contain
    /// several sources, so opening it supplies a slot without claiming a specific field.
    static func panel(_ tap: CardZoneTap, frame: TradingCardFrame, faceID: UUID?,
                      item: ExploreFeedItem, position: Int) -> ExploreSignalEvent? {
        guard let vehicleID = item.vehicleId, faceID == vehicleID else { return nil }
        let field = tap.stat?.field
        var event = make(.zonePanelOpen, item: item, position: position)
        switch (tap.zone, field) {
        case ("seller", "seller_type"), ("title", "title_status"): event.datumKey = field
        case ("cylinders", "cylinders"), ("set", nil): break
        case ("imprint", nil): event.datumKey = "design_credit"
        default: return nil
        }
        event.frameKey = frame.rawValue
        event.zoneKey = tap.zone
        return event
    }

    /// A tuning change: no card, so the item id is the sheet's name.
    static func makeTune(_ fields: [String], now: Date = Date()) -> ExploreSignalEvent {
        ExploreSignalEvent(id: UUID().uuidString.lowercased(), at: now.formatted(.iso8601),
                           sessionId: ExploreSignalLog.sessionID, itemId: "browse-tuning", vehicleId: nil,
                           source: "explore", kind: .tune, tuned: fields.joined(separator: ","))
    }
}

actor ExploreSignalLog {
    static let shared: ExploreSignalLog = {
        #if DEBUG
        // The test transport can only see an in-memory queue for this fixture launch.
        if FixtureBackend.isActive { return ExploreSignalLog(fileURL: nil) }
        #endif
        return ExploreSignalLog()
    }()
    /// The newest events kept. The file is rewritten when it passes this by `trimSlack`, so a busy
    /// session does not rewrite it on every event.
    static let maxEvents = 5_000
    static let trimSlack = 250
    static let uploadBatch = 200
    static let uploadFlagKey = "explore.signals.upload"
    /// One id per app launch, carried on every event.
    static let sessionID = UUID().uuidString.lowercased()

    private struct Stored: Codable {
        let event: ExploreSignalEvent
        let uploadOwner: UUID?
    }

    private let fileURL: URL?
    private var stored: [Stored]?
    private var uploading = false

    init(fileURL: URL? = ExploreSignalLog.defaultFileURL()) {
        self.fileURL = fileURL
    }

    static func defaultFileURL() -> URL? {
        guard let dir = try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                     appropriateFor: nil, create: true) else { return nil }
        return dir.appendingPathComponent("explore-signals.jsonl")
    }

    // MARK: Pure pieces (unit-tested)

    /// One event as one line of JSON (keys sorted, absent fields left out), nil if it cannot be encoded.
    static func encode(_ event: ExploreSignalEvent) -> String? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(event) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func decode(_ line: String) -> ExploreSignalEvent? {
        try? JSONDecoder().decode(ExploreSignalEvent.self, from: Data(line.utf8))
    }

    /// The newest `keep` items, order kept.
    static func trimmed<T>(_ items: [T], keep: Int) -> [T] {
        guard keep >= 0, items.count > keep else { return items }
        return Array(items.suffix(keep))
    }

    /// Snapshot synchronously at the interaction, before hopping to the queue actor.
    static func captureOwner(viewer: String?, authenticated: String?, enabled: Bool) -> UUID? {
        guard enabled, let viewer, let owner = UUID(uuidString: viewer),
              authenticated.flatMap(UUID.init(uuidString:)) == owner else { return nil }
        return owner
    }

    static func captureOwner(viewer: String?) -> UUID? {
        #if DEBUG
        if FixtureBackend.isActive && !ResearchActivityFixtures.capturesPanels { return nil }
        #endif
        return captureOwner(viewer: viewer, authenticated: SupabaseService.currentUserId,
                            enabled: uploadEnabled(.standard))
    }

    // MARK: Log

    func append(_ event: ExploreSignalEvent, uploadOwner: UUID?) {
        let entry = Stored(event: event, uploadOwner: uploadOwner)
        var all = load()
        all.append(entry)
        if all.count >= Self.maxEvents + Self.trimSlack {
            stored = Self.trimmed(all, keep: Self.maxEvents)
            rewrite()
        } else {
            stored = all
            guard let line = try? JSONEncoder().encode(entry) else { return }
            appendToFile(String(decoding: line, as: UTF8.self))
        }
    }

    /// Every event kept, oldest first, including records kept only on the device.
    func events() -> [ExploreSignalEvent] {
        load().map(\.event)
    }

    var count: Int { load().count }

    private func load() -> [Stored] {
        if let stored { return stored }
        var out: [Stored] = []
        if let fileURL, let data = try? Data(contentsOf: fileURL), let text = String(data: data, encoding: .utf8) {
            for line in text.split(separator: "\n", omittingEmptySubsequences: true) {
                if let entry = try? JSONDecoder().decode(Stored.self, from: Data(line.utf8)) {
                    out.append(entry)
                } else if let legacy = Self.decode(String(line)) {
                    out.append(Stored(event: legacy, uploadOwner: nil))
                }
            }
        }
        out = Self.trimmed(out, keep: Self.maxEvents)
        stored = out
        return out
    }

    private func appendToFile(_ line: String) {
        guard let fileURL else { return }
        let data = Data((line + "\n").utf8)
        if !FileManager.default.fileExists(atPath: fileURL.path) {
            FileManager.default.createFile(atPath: fileURL.path, contents: data)
            return
        }
        guard let handle = try? FileHandle(forWritingTo: fileURL) else { return }
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: data)
        try? handle.close()
    }

    private func rewrite() {
        guard let fileURL else { return }
        let encoder = JSONEncoder()
        do {
            var data = Data()
            for entry in stored ?? [] {
                data.append(try encoder.encode(entry))
                data.append(0x0A)
            }
            try data.write(to: fileURL, options: .atomic)
        } catch {
            NSLog("NukeCapture could not persist the Explore signal queue")
        }
    }

    // MARK: Upload

    private struct Params: Encodable {
        let p_events: [ExploreSignalEvent]
        let p_capture_user_id: UUID
    }

    private struct Receipt: Decodable {
        let ok: Bool
        let received: Int
        let accepted: Int
        let skipped: Int
        let skipped_ids: [UUID]
    }

    /// Repeats count as acknowledged. An invalid event stays in local history, outside the upload queue.
    static func skippedIDs(in data: Data, batch: [ExploreSignalEvent]) -> Set<UUID>? {
        guard let receipt = try? JSONDecoder().decode(Receipt.self, from: data), receipt.ok,
              receipt.received == batch.count, receipt.skipped == receipt.skipped_ids.count,
              (0...batch.count).contains(receipt.skipped),
              (0...(batch.count - receipt.skipped)).contains(receipt.accepted) else { return nil }
        let skipped = Set(receipt.skipped_ids)
        let sent = Set(batch.compactMap { UUID(uuidString: $0.id) })
        return skipped.count == receipt.skipped && skipped.isSubset(of: sent) ? skipped : nil
    }

    static func upload(owner: UUID, events: [ExploreSignalEvent]) async throws -> Data {
        try await SupabaseService.client.rpc("record_my_research_signals",
            params: Params(p_events: events, p_capture_user_id: owner)).execute().data
    }

    /// Upload is on unless the person turned it off; an absent key means on.
    static func uploadEnabled(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: uploadFlagKey) == nil ? true : defaults.bool(forKey: uploadFlagKey)
    }

    /// The wait after `failures` failed sends in a row: 30 s doubling, at most 30 minutes.
    static func backoff(failures: Int) -> TimeInterval {
        guard failures > 0 else { return 0 }
        return min(30 * pow(2, Double(min(failures, 10) - 1)), 1800)
    }

    /// Batches per flush, so a long backlog drains without one flush holding the actor for long.
    static let batchesPerFlush = 5

    private var failures = 0
    private var notBefore: Date = .distantPast

    func flushIfEnabled(defaults: UserDefaults = .standard, now: Date = Date(),
                        currentUser: () -> String? = { SupabaseService.currentUserId },
                        send: (UUID, [ExploreSignalEvent]) async throws -> Data = ExploreSignalLog.upload) async {
        guard !uploading, now >= notBefore, Self.uploadEnabled(defaults),
              let owner = currentUser().flatMap(UUID.init(uuidString:)) else { return }
        #if DEBUG
        if FixtureBackend.isActive && !ResearchActivityFixtures.capturesPanels { return }
        #endif
        uploading = true
        defer { uploading = false }
        for _ in 0..<Self.batchesPerFlush {
            guard Self.uploadEnabled(defaults), currentUser().flatMap(UUID.init(uuidString:)) == owner else { return }
            let eligible = load().lazy.filter { $0.uploadOwner == owner }
            let batch: [ExploreSignalEvent] = eligible.prefix(Self.uploadBatch).map(\.event)
            guard !batch.isEmpty else { return }
            do {
                let data = try await send(owner, batch)
                guard let skipped = Self.skippedIDs(in: data, batch: batch) else {
                    NSLog("NukeCapture Explore signal batch was not acknowledged")
                    failed(now)
                    return
                }
                let sent = Set(batch.map(\.id))
                stored = load().compactMap { entry in
                    guard entry.uploadOwner == owner, sent.contains(entry.event.id) else { return entry }
                    guard let id = UUID(uuidString: entry.event.id), skipped.contains(id) else { return nil }
                    return Stored(event: entry.event, uploadOwner: nil)
                }
                rewrite()
                failures = 0
                notBefore = .distantPast
                if batch.count < Self.uploadBatch { return }
            } catch {
                NSLog("NukeCapture Explore signal upload failed")
                failed(now)
                return
            }
        }
    }

    private func failed(_ now: Date) {
        failures += 1
        notBefore = now.addingTimeInterval(Self.backoff(failures: failures))
    }
}
