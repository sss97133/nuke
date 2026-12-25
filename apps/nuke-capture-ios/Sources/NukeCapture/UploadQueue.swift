// UploadQueue.swift — uploads that outlive the app.
//
// Until 2026-10-29 the original bytes went up inside the sync pass through the Supabase SDK, so the
// upload died with the app's suspension: the owner shot 311 frames on 10-28, opened the app twice the
// next day, and 80 landed (40 per open, one every 8 s), the rest waiting for the next open. The pass now
// hands each gated original to a background URLSession: iOS carries the transfer after the app is
// suspended or killed, relaunches the app in the background when it finishes, and the row is inserted
// then. The record lands within seconds of the bytes, with the app closed.
//
// Order of operations per photo (unchanged gates, see SyncEngine.processAsset):
//   site gate → settled/dedupe → contributor verdict → original bytes → on-device triage → camera gate
//   → (pixels eligible) write the bytes to the queue folder, persist the row the upload will insert,
//     start the transfer → the pass moves on.
//   On storage success: persist uploaded → insert and verify vehicle_images → tell SyncEngine (seen-set, counters,
//   subject acknowledgement) → delete the file. A refused session (401) keeps the item for a retry with
//   a fresh token. Storage rejections count toward the photo's attempts. A missing row receipt
//   keeps the storage checkpoint and the staged file.
//
// The queue is a JSON file in Application Support (not UserDefaults: it holds a row per photo). The
// state machine is a pure value (`UploadQueueState`) so the unit tests cover it without a session.

import Foundation
import Supabase
import UIKit

/// One photo owed to storage. The row it inserts was built when the original was read, so a relaunch
/// inserts it without touching PhotoKit again.
struct UploadItem: Codable, Equatable, Sendable {
    enum State: String, Codable, Sendable { case queued, uploading, uploaded }
    let assetID: String          // PHAsset.localIdentifier (one item per asset)
    let sha256: String
    let storagePath: String
    let fileName: String         // the bytes, inside UploadQueueState.directory
    let mimeType: String
    let seenKey: String          // "filename|bytes" for SyncEngine's dedupe set
    let userID: String
    let row: Data                // the encoded VehicleImageRow
    let privacyReceipt: DevicePrivacyReceipt?
    var state: State = .queued
    var attempts: Int = 0
    var createdAt: Date = Date()
    var lastError: String? = nil
    var transferID: String?       // legacy tasks used just the asset ID

    func stagedRow() throws -> VehicleImageRow {
        let payload = try JSONDecoder().decode(VehicleImageRow.self, from: row)
        guard payload.user_id == userID, payload.source == Config.sourceTag,
              payload.exif_data.uuid == assetID, payload.file_hash == sha256,
              payload.storage_path == storagePath, payload.mime_type == mimeType,
              storagePath == Config.storagePath(userId: userID, sha256: sha256, filename: payload.file_name)
        else { throw ImageLandingError.invalidSource }
        if let privacyReceipt {
            guard privacyReceipt.owner_user_id == userID, privacyReceipt.source_sha256 == sha256,
                  privacyReceipt.source_byte_length == payload.file_size else { throw ImageLandingError.invalidSource }
        }
        return payload
    }
}

/// Follow-up work, not a vehicle claim. The server's unfiled image remains the source of truth.
struct IdentityFollowupSource: Codable, Equatable, Sendable {
    let assetID: String
    let sha256: String
    let userID: String
    var methodVersion: String
    var privacyReceipt: DevicePrivacyReceipt? = nil
    var lastAttemptAt: Date? = nil
    /// The photo stays queued and is asked about again after this time.
    var heldUntil: Date? = nil
    /// Short retries in a row; a refusal about the photo starts the count again.
    var shortRetries: Int? = nil
    var key: String { [userID, assetID, sha256, methodVersion].joined(separator: "|") }
    /// The server gave a reason about the photo itself: its receipt, iOS version or privacy state.
    static let holdInterval: TimeInterval = 24 * 60 * 60
    static let firstRetry: TimeInterval = 15 * 60, longestRetry: TimeInterval = 4 * 60 * 60
    mutating func hold(_ hold: IdentityReadingPass.Hold, now: Date) {
        switch hold {
        case .aboutPhoto:
            shortRetries = nil
            heldUntil = now.addingTimeInterval(Self.holdInterval)
        case .shortRetry:
            let tries = shortRetries ?? 0
            shortRetries = tries + 1
            heldUntil = now.addingTimeInterval(min(Self.longestRetry, Self.firstRetry * pow(2, Double(min(tries, 10)))))
        }
    }
    /// A clock moved backwards never holds a photo longer than one interval.
    func isHeld(at now: Date) -> Bool {
        guard let heldUntil else { return false }
        return heldUntil > now && heldUntil.timeIntervalSince(now) <= Self.holdInterval
    }
    func matches(assetID: String?, sha256: String?, userID: String, methodVersion: String) -> Bool {
        self.userID == userID && self.assetID == assetID && self.sha256 == sha256 && self.methodVersion == methodVersion
    }
}

/// The queue's value: what is owed, what is in flight, what landed. Pure, so a test can drive it.
struct UploadQueueState: Codable, Equatable, Sendable {
    var items: [UploadItem] = []
    // Optional for queues written before identity follow-up existed.
    var identityFollowups: [IdentityFollowupSource]? = nil
    /// Rows inserted today (the Today screen's "landed" count), keyed by local day.
    var landedDay: String = ""
    var landedToday: Int = 0
    // Older device totals did not identify an account. Retain them without assigning them.
    var landedByUser: [String: Int]?

    /// Enqueue or no-op when the asset is already owed (the next pass finds it pending, never re-reads
    /// the original).
    @discardableResult
    mutating func enqueue(_ item: UploadItem) -> Bool {
        guard !items.contains(where: { $0.assetID == item.assetID }) else { return false }
        items.append(item)
        return true
    }

    func item(for assetID: String) -> UploadItem? { items.first { $0.assetID == assetID } }
    func isPending(assetID: String) -> Bool { items.contains { $0.assetID == assetID } }
    var queued: [UploadItem] { items.filter { $0.state == .queued } }
    var inFlight: [UploadItem] { items.filter { $0.state == .uploading } }

    mutating func markUploading(assetID: String, transferID: String? = nil) {
        guard let i = items.firstIndex(where: { $0.assetID == assetID }) else { return }
        items[i].state = .uploading
        items[i].transferID = transferID
        items[i].attempts += 1
    }

    func activeTransfer(_ description: String) -> UploadItem? {
        items.first { $0.state == .uploading && ($0.transferID ?? $0.assetID) == description }
    }

    /// Once storage has acknowledged the bytes, a relaunch owes only the row.
    mutating func markStored(_ item: UploadItem) {
        guard item.state == .uploading, let i = items.firstIndex(of: item) else { return }
        items[i].state = .uploaded
    }

    /// Rotate before the network wait so a timeout or process death cannot pin the first row.
    /// Only storage-acknowledged items move. The order of pending storage tasks is unchanged.
    mutating func nextStoredRetry(userID: String, inFlight: Set<String>) -> UploadItem? {
        guard let index = items.firstIndex(where: {
            $0.userID == userID && $0.state == .uploaded && !inFlight.contains($0.assetID)
        }) else { return nil }
        let item = items.remove(at: index)
        items.append(item)
        return item
    }

    /// Rows still owed to photos whose bytes are stored.
    func storedCount(userID: String) -> Int {
        items.lazy.filter { $0.state == .uploaded && $0.userID == userID }.count
    }

    /// Keep the rotated item first. Only it can retry an INSERT this wake. A few more
    /// storage acknowledgements can share a read without competing with new transfers.
    func storedReceiptBatch(startingWith item: UploadItem, inFlight: Set<String>) -> [UploadItem] {
        guard item.state == .uploaded, !inFlight.contains(item.assetID), items.contains(item) else { return [] }
        let rest = items.lazy.filter {
            $0.state == .uploaded && $0.userID == item.userID && $0.assetID != item.assetID && !inFlight.contains($0.assetID)
        }.prefix(23)
        return [item] + rest
    }

    /// The transfer finished and the row is in: the item leaves the queue.
    @discardableResult
    mutating func complete(_ item: UploadItem, currentUserID: String?, dayKey: String, identityMethodVersion: String? = nil) -> Bool {
        guard currentUserID == item.userID, item.state == .uploaded, let index = items.firstIndex(of: item) else { return false }
        if let method = identityMethodVersion {
            let source = IdentityFollowupSource(assetID: item.assetID, sha256: item.sha256, userID: item.userID, methodVersion: method,
                                               privacyReceipt: item.privacyReceipt)
            enqueueIdentity(source)
        }
        items.remove(at: index)
        if landedDay != dayKey { landedDay = dayKey; landedToday = 0; landedByUser = nil }
        landedToday += 1
        if landedByUser == nil { landedByUser = [:] }
        landedByUser?[item.userID, default: 0] += 1
        return true
    }

    mutating func enqueueIdentity(_ source: IdentityFollowupSource, recovering: Bool = false) {
        var pending = identityFollowups ?? []
        // A recovery query can finish after a newer original was acknowledged.
        if recovering, pending.contains(where: { $0.userID == source.userID && $0.assetID == source.assetID }) { return }
        // A changed original/method supersedes owed work, never the retained source or testimony.
        pending.removeAll { $0.userID == source.userID && $0.assetID == source.assetID && $0.key != source.key }
        if let i = pending.firstIndex(where: { $0.assetID == source.assetID && $0.key == source.key }) {
            if pending[i].privacyReceipt == nil, source.privacyReceipt != nil {
                pending[i].privacyReceipt = source.privacyReceipt
                pending[i].heldUntil = nil
                pending[i].shortRetries = nil
            }
        } else { pending.append(source) }
        identityFollowups = pending
    }

    mutating func identityBatch(userID: String, methodVersion: String, limit: Int, now: Date) -> [IdentityFollowupSource] {
        var pending = identityFollowups ?? []
        for i in pending.indices where pending[i].userID == userID { pending[i].methodVersion = methodVersion }
        // Half a batch is new arrivals and half is the longest-waiting retries, each filling the other's
        // spare room: a long run of new photos the server holds cannot take every turn from the rest.
        let own = pending.filter { $0.userID == userID && !$0.isHeld(at: now) }, size = max(0, limit)
        let fresh = own.filter { $0.lastAttemptAt == nil }
        let waiting = own.filter { $0.lastAttemptAt != nil }.sorted { $0.lastAttemptAt! < $1.lastAttemptAt! }
        let freshShare = min(fresh.count, max((size + 1) / 2, size - waiting.count))
        let batch = fresh.prefix(freshShare) + waiting.prefix(size - freshShare)
        let keys = Set(batch.map(\.key))
        for i in pending.indices where keys.contains(pending[i].key) { pending[i].lastAttemptAt = now }
        identityFollowups = pending
        return Array(batch)
    }

    mutating func finishIdentity(_ completedKeys: Set<String>) {
        guard !completedKeys.isEmpty else { return }
        identityFollowups?.removeAll { completedKeys.contains($0.key) }
    }

    /// Photos the turn had no time for get back the place they had before it, so the next turn starts with them.
    mutating func putBackIdentity(_ sources: [IdentityFollowupSource]) {
        let stamps = Dictionary(sources.map { ($0.key, $0.lastAttemptAt) }, uniquingKeysWith: { first, _ in first })
        guard !stamps.isEmpty, var pending = identityFollowups else { return }
        for i in pending.indices { if let stamp = stamps[pending[i].key] { pending[i].lastAttemptAt = stamp } }
        identityFollowups = pending
    }

    /// Keeps photos whose reading was not retained, and says when each is asked about again.
    mutating func holdIdentity(_ holds: [String: IdentityReadingPass.Hold], now: Date) {
        guard !holds.isEmpty, var pending = identityFollowups else { return }
        for i in pending.indices { if let hold = holds[pending[i].key] { pending[i].hold(hold, now: now) } }
        identityFollowups = pending
    }

    /// What queue.json holds. The follow-ups are stored one row each (IdentityFollowupStore).
    var checkpoint: UploadQueueState { var copy = self; copy.identityFollowups = nil; return copy }

    /// The transfer failed. A retryable failure returns the item to the queue; a final one
    /// drops it. Returns true when the item was dropped.
    @discardableResult
    mutating func fail(assetID: String, error: String, retryable: Bool, maxAttempts: Int) -> Bool {
        guard let i = items.firstIndex(where: { $0.assetID == assetID }) else { return false }
        items[i].lastError = error
        if retryable && items[i].attempts < maxAttempts {
            items[i].state = .queued
            return false
        }
        items.remove(at: i)
        return true
    }

    /// Items left `uploading` by a run that ended before its delegate fired (a kill mid-transfer) go back
    /// to `queued` when no task for them exists in the session.
    mutating func requeueOrphans(liveTaskIDs: Set<String>) {
        for i in items.indices where items[i].state == .uploading && !liveTaskIDs.contains(items[i].transferID ?? items[i].assetID) {
            items[i].state = .queued
        }
    }
}

/// The follow-ups on disk. A wake before the phone's first unlock cannot read them; until `load` succeeds nothing is
/// removed, and work that arrives meanwhile is merged in.
@MainActor
final class IdentityFollowupStore {
    private static let scope = "identity_followups"
    private let rows: QueueRowStore
    private var saved: [IdentityFollowupSource]?

    init(rows: QueueRowStore) { self.rows = rows }

    /// Merge what is on disk under what `state` already holds. Repeated calls after a success do nothing.
    func load(into state: inout UploadQueueState) throws {
        guard saved == nil else { return }
        let stored: [IdentityFollowupSource] = try rows.rows(scope: Self.scope)
        var held = state.identityFollowups ?? []
        // Same rule as enqueueIdentity: held work for an asset replaces what was stored for it, but keeps its receipt.
        let receipts = Dictionary(stored.map { ($0.key, $0.privacyReceipt) }, uniquingKeysWith: { first, _ in first })
        for i in held.indices where held[i].privacyReceipt == nil { held[i].privacyReceipt = receipts[held[i].key] ?? nil }
        let known = Set(held.map { [$0.userID, $0.assetID] })
        state.identityFollowups = stored.filter { !known.contains([$0.userID, $0.assetID]) } + held
        saved = stored
    }

    /// After a failed checkpoint the caller may roll its state back to before a load. Read the rows again, so none is
    /// taken for finished work and deleted.
    func forget() { saved = nil }

    func save(_ state: inout UploadQueueState) throws {
        if saved == nil, (state.identityFollowups ?? []).isEmpty { return }
        try load(into: &state)
        let now = state.identityFollowups ?? []
        try rows.save(scope: Self.scope, rows: now, previous: saved ?? [], key: \.key)
        saved = now
    }
}

/// Storage only. This never acknowledges a vehicle_images insert.
enum UploadResponseClass: Equatable {
    case success          // 2xx, or 409 / "already exists" (the path is the bytes' hash: same photo)
    case refusedSession   // 401: retry with a fresh token, then stop
    case transient        // 408, 425, 429, 5xx: iOS or the next pass retries; nothing counts against the photo
    case rejected         // other 4xx: the request itself is wrong; drop after noting one attempt

    static func existingObject(status: Int?, code: String?, message: String) -> Bool {
        guard status == 400 || status == 409 else { return false }
        if let code { return ["duplicate", "keyalreadyexists", "resourcealreadyexists"].contains(code.lowercased()) }
        return ["duplicate", "the resource already exists"].contains(message.lowercased())
    }

    static func classify(status: Int, body: String) -> UploadResponseClass {
        let lower = body.lowercased()
        switch status {
        case 200..<300: return .success
        case 400, 409:
            struct StorageReply: Decodable { let error: String?; let message: String? }
            let error = try? JSONDecoder().decode(StorageReply.self, from: Data(body.utf8))
            return existingObject(status: status, code: error?.error, message: error?.message ?? body) ? .success : .rejected
        case 401: return .refusedSession
        case 408, 425, 429, 500..<600: return .transient
        case 402 where lower.contains("quota") || lower.contains("exceed"): return .transient
        default: return .rejected
        }
    }
}

/// One retry at a time per account, independent of fresh transfer callbacks; overlapping wakes share it.
/// It goes on to the next stored row only while the last request settled one, so a slow or refusing server
/// still costs one request per wake. It used to stop after one batch either way: rows that were already on
/// the server kept the queue non-empty, and every wake booked another one.
@MainActor
final class StoredRowRetries {
    private var running = Set<String>()
    private var current: Task<Void, Never>?
    /// started, then one of drained, no_progress or cancelled; `gated` is a wake that was not allowed to try.
    var tally = ReportTally()

    @discardableResult
    func schedule(userID: String, next: @escaping () -> UploadItem?,
                  retry: @escaping (UploadItem) async -> Bool) -> Task<Void, Never>? {
        guard !running.contains(userID), let first = next() else { return nil }
        running.insert(userID)
        tally.count("started")
        let task = Task(priority: .utility) {
            defer { running.remove(userID) }
            var item: UploadItem? = first
            var progressed = true
            while progressed, !Task.isCancelled, let turn = item {
                progressed = await retry(turn)
                item = progressed && !Task.isCancelled ? next() : nil
            }
            tally.count(Task.isCancelled ? "cancelled" : progressed ? "drained" : "no_progress")
        }
        current = task
        return task
    }

    /// Returns when the running retry has ended. Cancelling the caller (a background task that expired)
    /// cancels the retry too; an unconfirmed row keeps its place in the queue.
    func finish() async {
        guard let task = current else { return }
        await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
    }
}

/// The background URLSession that carries the originals, and the insert that follows each one.
@MainActor
final class BackgroundUploader: NSObject, ObservableObject {
    static let shared = BackgroundUploader()

    @Published private(set) var queuedCount = 0
    @Published private(set) var inFlightCount = 0
    @Published private(set) var landedToday = 0
    @Published private(set) var lastError: String?

    private(set) var state = UploadQueueState()
    private let fm = FileManager.default
    private let stateURL: URL
    private let followups = IdentityFollowupStore(rows: .onDisk("nuke-identity-followups.sqlite"))
    private let directory: URL
    /// The small JPEGs owed beside landed originals (PhotoCopy.swift), in their own file.
    private var copies = PhotoCopyQueue()
    private let copiesURL: URL
    private var copyTask: Task<Void, Never>?
    private var session: URLSession!
    /// Response bodies per task, for the error text (small: storage answers in a few hundred bytes).
    private var bodies: [Int: Data] = [:]
    /// iOS hands this over when it relaunches the app for the session's events; called once every
    /// completion (transfer + insert) of that wake has been handled.
    private var relaunchCompletion: (() -> Void)?
    private var insertsInFlight = Set<String>()
    private let storedRetries = StoredRowRetries()
    private var identityTask: Task<Void, Never>?
    private var identityRunning = false
    private var lastIdentityAttempt: Date?
    private var recoveredIdentityUsers = Set<String>()
    private var identityRecoveryTask: Task<Void, Never>?

    private override init() {
        let support = (try? fm.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true))
            ?? fm.temporaryDirectory
        directory = support.appendingPathComponent("capture-upload-queue", isDirectory: true)
        stateURL = directory.appendingPathComponent("queue.json")
        copiesURL = directory.appendingPathComponent("copies.json")
        super.init()
        try? fm.createDirectory(at: directory, withIntermediateDirectories: true)
        if let data = try? Data(contentsOf: stateURL), let decoded = try? JSONDecoder().decode(UploadQueueState.self, from: data) {
            state = decoded
        }
        // Builds through 224 kept the follow-ups inside queue.json: rows first, then the file without them.
        if state.identityFollowups != nil { persist() } else { try? followups.load(into: &state) }
        if let data = try? Data(contentsOf: copiesURL), let decoded = try? JSONDecoder().decode(PhotoCopyQueue.self, from: data) {
            copies = decoded
        }
        let config = URLSessionConfiguration.background(withIdentifier: Config.uploadSessionID)
        config.isDiscretionary = false          // the owner wants the frame up now, not when iOS feels like it
        config.sessionSendsLaunchEvents = true  // relaunch us to insert the row
        config.waitsForConnectivity = true
        config.allowsCellularAccess = true      // a just-taken frame goes up on whatever link is there (the owner's call, 2026-10-29)
        session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
        publish()
    }

    // ─── Enqueue (from the sync pass) ─────────────────────────────────────────

    func pendingOutcome(assetID: String, userID: String) -> SyncEngine.AssetOutcome? {
        guard let item = state.item(for: assetID) else { return nil }
        return item.userID == userID ? .queued : .handledLocally
    }

    /// Write the bytes beside the queue and start the transfer. Returns false when the asset was already
    /// owed. Never reads PhotoKit; the caller already passed every gate.
    @discardableResult
    func enqueue(assetID: String, data: Data, sha256: String, storagePath: String, mimeType: String,
                 seenKey: String, userID: String, row: Data, privacyReceipt: DevicePrivacyReceipt?) -> Bool {
        guard SupabaseService.currentUserId == userID, !state.isPending(assetID: assetID) else { return false }
        let fileName = sha256 + "-" + String(assetID.hashValue.magnitude) + ".bin"
        do {
            try data.write(to: directory.appendingPathComponent(fileName), options: .atomic)
        } catch {
            lastError = "could not stage the photo: \(error.localizedDescription)"
            return false
        }
        let item = UploadItem(assetID: assetID, sha256: sha256, storagePath: storagePath, fileName: fileName,
                              mimeType: mimeType, seenKey: seenKey, userID: userID, row: row, privacyReceipt: privacyReceipt)
        state.enqueue(item)
        guard persist() else {
            state.items.removeAll { $0 == item }
            try? fm.removeItem(at: directory.appendingPathComponent(fileName))
            publish()
            return false
        }
        Task { await resume(retryStored: false) }
        return true
    }

    /// Start every queued item that has no live task. Safe to call on every pass, wake and foreground.
    func resume(retryStored: Bool = true) async {
        guard let userID = SupabaseService.currentUserId else { return }
        try? followups.load(into: &state)
        // Only library photos wait here (a picked one is sent directly). Turned off with photos waiting: they stay here.
        guard await PhotoSharing.shared.allowsLibrary(), SupabaseService.currentUserId == userID else {
            // No answer yet is not a no: transfers already running finish, and nothing new starts.
            // iOS is told the wake is over when the session's own events end, never from here.
            if PhotoSharing.shared.state == .byHand { for task in await liveTasks() { task.cancel() } }
            return
        }
        if !recoveredIdentityUsers.contains(userID), identityRecoveryTask == nil {
            // Never put a metadata query ahead of starting an original's transfer.
            identityRecoveryTask = Task { [weak self] in
                guard let self else { return }
                defer { self.identityRecoveryTask = nil }
                do {
                    // Recent landed captures only; no historical paid/discovery enrollment.
                    let sources = try await AttributionEngine.shared.recentAcknowledgedSources(userID: userID)
                    guard SupabaseService.currentUserId == userID else { return }
                    try self.followups.load(into: &self.state)
                    for source in sources { self.state.enqueueIdentity(source, recovering: true) }
                    if self.persist() { self.recoveredIdentityUsers.insert(userID) }
                    self.requestIdentityFollowup()
                } catch {
                    self.lastError = "Recent photo filing could not resume: \(ReadFailure.text(error))"
                }
            }
        }
        requestIdentityFollowup()
        let observed = Set(state.inFlight.map { $0.transferID ?? $0.assetID })
        let live = await liveTasks()
        guard SupabaseService.currentUserId == userID else { return }
        // Another resume can have started a transfer while the session was taking its snapshot.
        let started = Set(state.inFlight.map { $0.transferID ?? $0.assetID }).subtracting(observed)
        state.requeueOrphans(liveTaskIDs: started.union(live.compactMap(\.taskDescription)))
        if state.queued.contains(where: { $0.userID == userID }) {
            guard let token = await SupabaseService.accessToken(), SupabaseService.currentUserId == userID else {
                lastError = "no session for the upload"
                persist()
                return
            }
            var tasks: [URLSessionUploadTask] = []
            for item in state.queued where item.userID == userID {
                guard (try? item.stagedRow()) != nil else {
                    lastError = ImageLandingError.invalidSource.localizedDescription
                    continue
                }
                let file = directory.appendingPathComponent(item.fileName)
                guard fm.fileExists(atPath: file.path) else {
                    state.fail(assetID: item.assetID, error: "staged bytes missing", retryable: false, maxAttempts: Config.maxAttemptsPerAsset)
                    continue
                }
                var request = SupabaseService.storageUploadRequest(path: item.storagePath, mimeType: item.mimeType, accessToken: token)
                request.timeoutInterval = 300
                let task = session.uploadTask(with: request, fromFile: file)
                let transferID = UUID().uuidString
                task.taskDescription = transferID
                state.markUploading(assetID: item.assetID, transferID: transferID)
                tasks.append(task)
            }
            if persist() { tasks.forEach { $0.resume() } }
            else { tasks.forEach { $0.cancel() } }
        }
        if retryStored, !Task.isCancelled, !SyncEngine.shared.isPaused, !SyncEngine.deviceTooHot {
            storedRetries.schedule(userID: userID, next: { [weak self] in
                guard let self, let item = state.nextStoredRetry(userID: userID, inFlight: insertsInFlight),
                      persist() else { return nil }
                return item
            }, retry: { [weak self] item in
                guard let self else { return false }
                let owed = self.state.storedCount(userID: userID)
                await self.retryStoredRows(item)
                let settled = owed - self.state.storedCount(userID: userID)
                if settled > 0 { self.storedRetries.tally.count("rows_settled", by: settled) }
                return settled > 0
            })
        } else if retryStored, state.storedCount(userID: userID) > 0 {
            storedRetries.tally.count("gated")
        }
        sendCopies()
        publish()
    }

    /// Called by the app delegate when iOS relaunched us for this session's events.
    func attachRelaunchCompletion(_ handler: @escaping () -> Void) {
        relaunchCompletion = handler
    }

    // ─── Completion ───────────────────────────────────────────────────────────

    private func handle(taskID: String, url: URL?, status: Int?, body: String, transportError: Error?) async {
        guard let item = state.activeTransfer(taskID),
              url == SupabaseService.storageUploadRequest(path: item.storagePath, mimeType: item.mimeType, accessToken: "").url
        else { return }
        let assetID = item.assetID
        let response = UploadResponseClass.classify(status: status ?? 0, body: body)
        if SupabaseService.currentUserId != item.userID && (transportError != nil || response != .success) {
            // Never charge a different account for this transfer or insert with its token.
            state.fail(assetID: assetID, error: "waiting for original account", retryable: true, maxAttempts: Int.max)
            persist()
            return
        }
        if let transportError {
            // Network: the background session already waited for connectivity; keep the item for the
            // next resume. Nothing counts against the photo.
            let text = transportError.localizedDescription
            state.fail(assetID: assetID, error: text, retryable: true, maxAttempts: Int.max)
            lastError = text
            persist()
            return
        }
        switch response {
        case .success:
            state.markStored(item)
            guard persist(), let stored = state.item(for: assetID) else { return }
            // A background wake can land here before anything has asked whose library may send, and the guard refuses until
            // someone has. A no changes nothing here: the guard holds the row, and the item waits.
            _ = await PhotoSharing.shared.allowsLibrary()
            await finishRow(stored)
            return
        case .refusedSession:
            // The token staged with the transfer expired before iOS ran it. One retry with a fresh
            // token; a second refusal is the account, not the photo.
            let dropped = state.fail(assetID: assetID, error: "HTTP 401", retryable: item.attempts < 2, maxAttempts: 2)
            if dropped { SyncEngine.shared.noteSessionRefused() }
        case .transient:
            state.fail(assetID: assetID, error: "HTTP \(status ?? 0)", retryable: true, maxAttempts: Int.max)
            lastError = "storage answered \(status ?? 0); will retry"
        case .rejected:
            let text = "HTTP \(status ?? 0): \(body.prefix(120))"
            try? fm.removeItem(at: directory.appendingPathComponent(item.fileName))
            state.fail(assetID: assetID, error: text, retryable: false, maxAttempts: 0)
            SyncEngine.shared.uploadRejected(assetID: assetID, message: text)
            lastError = text
        }
        persist()
    }

    var storedOwed: Int { SupabaseService.currentUserId.map { state.storedCount(userID: $0) } ?? 0 }
    func takeStoredRetryTally() -> [String: Int] { storedRetries.tally.take() }

    /// Resume, then wait for the stored rows to settle. A background task must call this before it reads
    /// `queuedCount` or reports itself done: iOS suspends the app at that point, mid-settlement.
    func resumeAndSettle() async {
        await resume()
        await storedRetries.finish()
    }

    private func retryStoredRows(_ first: UploadItem) async {
        func mayContinue() -> Bool {
            !Task.isCancelled && !SyncEngine.shared.isPaused && !SyncEngine.deviceTooHot &&
            SupabaseService.currentUserId == first.userID
        }
        guard mayContinue() else { return }
        let batch = state.storedReceiptBatch(startingWith: first, inFlight: insertsInFlight)
        guard !batch.isEmpty else { return }
        if batch.count > 1 {
            do {
                let confirmed = try await SupabaseService.confirmedStoredUploads(batch, userID: first.userID)
                guard mayContinue() else { return }
                for item in confirmed where !insertsInFlight.contains(item.assetID) {
                    settleVerifiedRow(item)
                }
                // Sync may have flushed before the receipts arrived. Don't let a
                // missing first row's write hold the other acknowledgements up.
                if !confirmed.isEmpty {
                    Task {
                        guard SupabaseService.currentUserId == first.userID else { return }
                        await LibraryInventory.shared.flushOutcomes()
                    }
                }
                if confirmed.contains(first) { return }
            } catch ImageLandingError.accountChanged {
                return
            } catch {
                if SupabaseService.isAuthFailure(error) {
                    if SupabaseService.currentUserId == first.userID { SyncEngine.shared.noteSessionRefused() }
                    return
                }
                // A failed read proves nothing. Leave the normal single retry available.
            }
        }
        guard mayContinue(), state.item(for: first.assetID) == first else { return }
        await finishRow(first)
        if SupabaseService.currentUserId == first.userID { await LibraryInventory.shared.flushOutcomes() }
    }

    /// Re-entered on relaunch. Only this exact persisted item can consume the receipt.
    private func finishRow(_ item: UploadItem) async {
        guard item.state == .uploaded, state.item(for: item.assetID) == item,
              SupabaseService.currentUserId == item.userID, insertsInFlight.insert(item.assetID).inserted else { return }
        defer {
            insertsInFlight.remove(item.assetID)
            finishRelaunchIfIdle()
        }
        do {
            try await SupabaseService.insertImageRow(item.stagedRow())
        } catch {
            // A failed receipt read, including a conflict on some other key, proves nothing about
            // this photo. Keep its file and uploaded checkpoint for the next wake.
            guard SupabaseService.currentUserId == item.userID else { return }
            if SupabaseService.isAuthFailure(error) { SyncEngine.shared.noteSessionRefused() }
            lastError = ImageLandingError.unconfirmed.localizedDescription
            return
        }
        settleVerifiedRow(item)
    }

    private func settleVerifiedRow(_ item: UploadItem) {
        let before = state
        guard state.complete(item, currentUserID: SupabaseService.currentUserId, dayKey: Self.dayKey(Date()),
                             identityMethodVersion: LibraryIngest.identityMethodVersion) else { return }
        guard persist() else { state = before; publish(); return }
        // The staged original is the copy's source, so it stays until the copy is made.
        if copies.owe(userID: item.userID, sha256: item.sha256, source: item.fileName), persistCopies() {
            sendCopies()
        } else {
            copies.items.removeAll { $0.source == item.fileName }
            try? fm.removeItem(at: directory.appendingPathComponent(item.fileName))
        }
        lastError = nil
        SyncEngine.shared.uploadLanded(assetID: item.assetID, seenKey: item.seenKey, sha256: item.sha256,
                                       userID: item.userID, privacyReceipt: item.privacyReceipt)
    }

    // ─── The small copy beside a landed original (PhotoCopy.swift) ────────────

    /// Make and send every copy this person is owed, one at a time, after the originals.
    private func sendCopies() {
        guard copyTask == nil, let userID = SupabaseService.currentUserId,
              copies.items.contains(where: { $0.userID == userID }) else { return }
        copyTask = Task(priority: .utility) { [weak self] in
            guard let self else { return }
            // A photo can land while the last copies are being sent; go round again for it.
            while await self.drainCopies(userID: userID), self.copies.nextToMake(userID: userID) != nil,
                  !SyncEngine.shared.isPaused, !SyncEngine.deviceTooHot, SupabaseService.currentUserId == userID {}
            self.copyTask = nil
            self.finishRelaunchIfIdle()
        }
    }

    /// False when the owed list could not be saved: nothing more is tried until the next wake.
    private func drainCopies(userID: String) async -> Bool {
        while !SyncEngine.shared.isPaused, !SyncEngine.deviceTooHot, let item = copies.nextToMake(userID: userID),
              let source = item.source {
            let from = directory.appendingPathComponent(source)
            let name = item.sha256 + "-" + UUID().uuidString + ".jpg"
            let to = directory.appendingPathComponent(name)
            let written = await Task.detached(priority: .utility) { () -> Bool in
                guard let jpeg = PhotoCopy.jpeg(from: from) else { return false }
                return (try? jpeg.write(to: to, options: .atomic)) != nil
            }.value
            let before = copies
            if written { copies.made(item, file: name) } else { copies.remove(item) }
            guard persistCopies() else {
                copies = before
                try? fm.removeItem(at: to)
                return false
            }
            try? fm.removeItem(at: from)
        }
        let observed = Set(copies.items.compactMap(\.transferID))
        let live = Set(await liveTasks().compactMap(\.taskDescription))
        copies.requeueOrphans(live: live.union(Set(copies.items.compactMap(\.transferID)).subtracting(observed)))
        guard !copies.ready(userID: userID).isEmpty, !SyncEngine.shared.isPaused,
              let token = await SupabaseService.accessToken(), SupabaseService.currentUserId == userID else { return true }
        var tasks: [URLSessionUploadTask] = []
        for item in copies.ready(userID: userID) {
            guard let file = item.file.map({ directory.appendingPathComponent($0) }), fm.fileExists(atPath: file.path) else {
                copies.remove(item)
                continue
            }
            var request = SupabaseService.storageUploadRequest(path: item.path, mimeType: "image/jpeg", accessToken: token)
            request.timeoutInterval = 300
            let task = session.uploadTask(with: request, fromFile: file)
            let id = PhotoCopyQueue.taskPrefix + UUID().uuidString
            task.taskDescription = id
            copies.started(item, transferID: id)
            tasks.append(task)
        }
        guard persistCopies() else {
            tasks.forEach { $0.cancel() }
            return false
        }
        tasks.forEach { $0.resume() }
        return true
    }

    private func handleCopy(_ id: String, status: Int?, body: String, transportError: Error?) {
        guard let item = copies.transfer(id) else { return }
        let answer = transportError == nil ? UploadResponseClass.classify(status: status ?? 0, body: body) : .transient
        switch answer {
        case .success:
            copies.remove(item)
            item.files.forEach { try? fm.removeItem(at: directory.appendingPathComponent($0)) }
        case .transient:
            copies.failed(item, counts: false)
        case .refusedSession, .rejected:
            if copies.failed(item, counts: true) {
                item.files.forEach { try? fm.removeItem(at: directory.appendingPathComponent($0)) }
            }
        }
        persistCopies()
    }

    @discardableResult
    private func persistCopies() -> Bool {
        do { try JSONEncoder().encode(copies).write(to: copiesURL, options: .atomic) } catch { return false }
        return true
    }

    private func liveTasks() async -> [URLSessionTask] {
        await withCheckedContinuation { c in session.getAllTasks { c.resume(returning: $0) } }
    }

    @discardableResult
    private func persist() -> Bool {
        do {
            // Follow-ups first: a kill between the two repeats a follow-up, never loses one.
            try followups.save(&state)
            try JSONEncoder().encode(state.checkpoint).write(to: stateURL, options: .atomic)
        } catch {
            followups.forget()
            lastError = "Upload follow-up could not be saved: \(error.localizedDescription)"
            publish()
            return false
        }
        publish()
        return true
    }

    /// Coalesce arrivals. Fresh identity OCR is tiny and local while the app is active and cool;
    /// the existing charging job carries the larger budget. A held source stays persisted.
    func requestIdentityFollowup(after minimumDelay: TimeInterval = 2) {
        guard identityTask == nil, let userID = SupabaseService.currentUserId,
              (state.identityFollowups ?? []).contains(where: { $0.userID == userID }),
              UIApplication.shared.applicationState == .active else { return }
        let elapsed = lastIdentityAttempt.map { Date().timeIntervalSince($0) } ?? 15
        let delay = elapsed >= 0 ? max(minimumDelay, 15 - elapsed) : minimumDelay
        identityTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard let self, !Task.isCancelled else { return }
            self.identityTask = nil
            let progressed = await self.drainIdentityFollowups(ocrBudget: 2)
            // Only pending metadata is polled while held; no original is read until the gates pass.
            self.requestIdentityFollowup(after: progressed ? 2 : 60)
        }
    }

    /// Photos waiting out a hold, as asset and original hash. No other read asks about them meanwhile.
    func heldIdentitySources(userID: String, now: Date = Date()) -> Set<[String]> {
        Set((state.identityFollowups ?? []).filter { $0.userID == userID && $0.isHeld(at: now) }.map { [$0.assetID, $0.sha256] })
    }

    /// Returns true only when at least one follow-up left the queue. In the background `ocrBudget` is also
    /// the most photos taken. With a `timeLimit` no new photo or group starts after it.
    @discardableResult
    func drainIdentityFollowups(ocrBudget: Int, background: Bool = false, timeLimit: TimeInterval? = nil) async -> Bool {
        guard !identityRunning, !Task.isCancelled, !SyncEngine.shared.isPaused, let userID = SupabaseService.currentUserId,
              (background ? !SyncEngine.deviceTooHot : ProcessInfo.processInfo.thermalState == .nominal), !SyncEngine.lowPowerHolds,
              background || UIApplication.shared.applicationState == .active else { return false }
        guard await PhotoSharing.shared.allowsLibrary(), SupabaseService.currentUserId == userID, !identityRunning else { return false }
        let now = Date()
        if !background, let last = lastIdentityAttempt, now.timeIntervalSince(last) >= 0,
           now.timeIntervalSince(last) < 15 { return false }
        identityRunning = true
        defer { identityRunning = false }
        let mayContinue = {
            SupabaseService.currentUserId == userID && !SyncEngine.shared.isPaused &&
            !Task.isCancelled && !SyncEngine.lowPowerHolds &&
            (background ? !SyncEngine.deviceTooHot : ProcessInfo.processInfo.thermalState == .nominal && UIApplication.shared.applicationState == .active)
        }
        var unreachedCount = 0
        let outcome = await IdentityFollowupTurn.run(limit: background ? min(200, ocrBudget) : 2, timeLimit: timeLimit,
                                                     mayContinue: mayContinue, next: { size in
            let batch = self.state.identityBatch(userID: userID, methodVersion: LibraryIngest.identityMethodVersion, limit: size, now: Date())
            guard !batch.isEmpty, self.persist() else { return [] }
            self.lastIdentityAttempt = Date()
            return batch
        }, read: { sources, mayStart in
            let qualified = await self.recoverPrivacy(sources, userID: userID, background: background, mayContinue: mayContinue)
            guard mayContinue() else { return ([], [:], true) }
            let result = await AttributionEngine.shared.runAcknowledged(sources: qualified, ocrBudget: ocrBudget, mayStart: mayStart)
            let unreached = AttributionEngine.shared.unreachedFollowupKeys
            unreachedCount += unreached.count
            self.state.putBackIdentity(sources.filter { unreached.contains($0.key) })
            return result
        }, finish: { completed, held in
            self.state.finishIdentity(completed)
            self.state.holdIdentity(held, now: Date())
            self.persist()
        })
        if timeLimit != nil { AttributionEngine.reportTurn(outcome, unreached: unreachedCount, userId: userID) }
        // A turn that finished nothing leaves the charging job free to run the general read.
        return outcome.finished > 0
    }

    private func recoverPrivacy(_ sources: [IdentityFollowupSource], userID: String, background: Bool,
                                mayContinue: @escaping () -> Bool) async -> [IdentityFollowupSource] {
        var qualified: [IdentityFollowupSource] = []
        for source in sources {
            // Historical recovery can have an exact uploaded hash but no privacy witness.
            // Only this existing foreground lease may repair it; no background activation.
            if source.privacyReceipt == nil && background { continue }
            do {
                let enriched = try await IdentityFollowupPrivacy.recover(source, userID: userID,
                    mayContinue: mayContinue, persist: { enriched in
                        guard self.state.identityFollowups?.contains(where: { $0.key == enriched.key }) == true else {
                            throw SubjectReinspectionFailure.scope
                        }
                        let previous = self.state
                        self.state.enqueueIdentity(enriched)
                        guard self.persist() else {
                            self.state = previous
                            throw SubjectReinspectionFailure.unavailable
                        }
                    })
                qualified.append(enriched)
            } catch {
                lastError = "Photo source review waits for its exact local original and completed privacy read."
            }
        }
        return qualified
    }

    private func publish() {
        let account = SupabaseService.currentUserId
        let own = state.items.filter { $0.userID == account }
        inFlightCount = own.filter { $0.state == .uploading }.count
        queuedCount = own.count - inFlightCount
        landedToday = state.landedDay == Self.dayKey(Date()) ? account.flatMap { state.landedByUser?[$0] } ?? 0 : 0
    }

    nonisolated static func dayKey(_ date: Date) -> String {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.timeZone = .current
        return f.string(from: date)
    }

    private func finishRelaunchIfIdle() {
        guard let done = relaunchCompletion, insertsInFlight.isEmpty, copyTask == nil else { return }
        relaunchCompletion = nil
        done()
    }
}

extension BackgroundUploader: URLSessionDataDelegate {
    nonisolated func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        let id = dataTask.taskIdentifier
        Task { @MainActor in
            var buf = self.bodies[id] ?? Data()
            if buf.count < 4096 { buf.append(data.prefix(4096 - buf.count)) }
            self.bodies[id] = buf
        }
    }

    nonisolated func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let id = task.taskIdentifier
        let taskID = task.taskDescription
        let url = task.originalRequest?.url
        let status = (task.response as? HTTPURLResponse)?.statusCode
        Task { @MainActor in
            let body = String(data: self.bodies.removeValue(forKey: id) ?? Data(), encoding: .utf8) ?? ""
            if let taskID, taskID.hasPrefix(PhotoCopyQueue.taskPrefix) {
                self.handleCopy(taskID, status: status, body: body, transportError: error)
            } else if let taskID { await self.handle(taskID: taskID, url: url, status: status, body: body, transportError: error) }
            self.finishRelaunchIfIdle()
        }
    }

    nonisolated func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        Task { @MainActor in self.finishRelaunchIfIdle() }
    }
}
