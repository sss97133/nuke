// WorkLiveActivity.swift — drives the photo-work Live Activity (Dynamic Island + Lock Screen).
//
// Replaces the old top-of-app ingest bar (CaptureIngestBar as a safeAreaInset), which showed whenever
// ANY capture_upload_status row existed in the last six hours, finished or not. Rows the server
// leaves at stage "uploaded" for days kept it up indefinitely, and as a top inset it pushed every
// tab down and opened a 340 pt list over the screen when touched.
//
// The rule now: the activity exists only while work is actually moving, and ends itself when it
// stops.
//   * Analysis is live while a row is unsettled AND was created or touched in the last
//     `stallWindow`. A row the server has not moved for that long is not "in progress" any more.
//   * Upload is live while the phone is sending (SyncEngine.isSyncing or a transfer in flight),
//     not while a queue merely waits for a charger, a pause or a cool phone.
//   * Counts are real: analysis shows settled / rows in this run; upload shows photos still owed;
//     the ETA comes only from SyncEngine's measured upload rate. Unknown size = indeterminate.
//   * Updates are coalesced (`minUpdateInterval`) and skipped when nothing visible changed; the
//     end is debounced (`endGrace`) so the gap between an upload pass and the server's first
//     write does not flap the island.
//   * On launch any activity left by an earlier process is adopted only if work is still live
//     after the first read; otherwise it is ended.
//   * What it shows (owner, 2026-12-03): one glass marble holding the photo the server read last
//     (get_analysis_stream, newest frame since the run began), drifting while the app runs. Nothing
//     can update it once the app is suspended (no push token), so leaving the app while only server
//     analysis is live ends it instead of leaving a frozen sticker on the Lock Screen.

import ActivityKit
import Combine
import Foundation
import Supabase
import UIKit

// MARK: - Pure derivation (unit-tested)

enum WorkLiveProgress {
    /// An unsettled row untouched for longer than this is waiting, not working.
    static let stallWindow: TimeInterval = 45 * 60

    struct Uploads: Equatable {
        var sending = false
        var owed = 0
        var perMinute: Double = 0
        /// Paused, too hot or Low Power: nothing will move, so nothing is "in progress".
        var held = false

        static let idle = Uploads()
    }

    /// The rows that are live analysis work right now.
    static func liveRows(_ rows: [CaptureUploadRow], now: Date) -> [CaptureUploadRow] {
        rows.filter { row in
            guard row.isAnalysisWork else { return false }
            guard let touched = [row.updatedAt, row.stepUpdatedAt, row.createdAt].compactMap({ $0 }).max() else { return false }
            return now.timeIntervalSince(touched) <= stallWindow
        }
    }

    /// The earliest moment of the run the live rows belong to (where counting starts).
    static func runStart(_ rows: [CaptureUploadRow], now: Date) -> Date? {
        liveRows(rows, now: now).compactMap { $0.createdAt ?? $0.updatedAt }.min()
    }

    /// The state to show, or nil when nothing is moving (the activity should end).
    /// `since` is when the current run began; rows created since then count toward its total.
    static func state(rows: [CaptureUploadRow], names: [String: String], uploads: Uploads,
                      since: Date?, now: Date) -> NukeWorkAttributes.ContentState? {
        let live = liveRows(rows, now: now)
        let owed = max(0, uploads.owed)
        let uploading = uploads.sending && !uploads.held

        if !live.isEmpty {
            let start = [since, runStart(rows, now: now)].compactMap { $0 }.min() ?? now
            let liveIDs = Set(live.map(\.id))
            let run = rows.filter { row in
                guard row.terminal == nil else { return false }
                if liveIDs.contains(row.id) { return true }
                guard let t = row.createdAt ?? row.updatedAt else { return false }
                return t >= start
            }
            let settled = run.filter { $0.stage.isSettled }
            let failed = run.filter { $0.stage == .failed }.count
            return .init(phase: .analyzing, completed: settled.count, total: run.count,
                         toUpload: uploading ? owed : 0, failed: failed, etaMinutes: nil,
                         detail: live.allSatisfy({ $0.stage == .uploaded }) && settled.isEmpty
                            ? "waiting for the server" : vehicleDetail(run, names: names))
        }
        if uploading {
            var eta: Int?
            if owed > 0, uploads.perMinute > 0.5 { eta = Int((Double(owed) / uploads.perMinute).rounded(.up)) }
            return .init(phase: .uploading, completed: 0, total: nil, toUpload: owed, failed: 0,
                         etaMinutes: eta, detail: nil)
        }
        return nil
    }

    /// The final frame shown as the activity ends: what this run finished.
    static func doneState(rows: [CaptureUploadRow], since: Date?, last: NukeWorkAttributes.ContentState?) -> NukeWorkAttributes.ContentState {
        var run: [CaptureUploadRow] = []
        if let since {
            run = rows.filter { row in
                guard row.terminal == nil else { return false }
                guard let t = row.createdAt ?? row.updatedAt else { return false }
                return t >= since
            }
        }
        let settled = run.filter { $0.stage.isSettled }.count
        let failed = run.filter { $0.stage == .failed }.count
        return .init(phase: .done, completed: settled, total: settled > 0 ? settled : last?.total,
                     toUpload: 0, failed: failed, etaMinutes: nil, detail: nil)
    }

    /// "on 1973 Firebird" when the run's attached photos are on one vehicle; nil otherwise.
    static func vehicleDetail(_ run: [CaptureUploadRow], names: [String: String]) -> String? {
        let named = Set(run.filter { $0.isOnVehicle && $0.stage != .failed }
            .map { CaptureIngestSummary.vehicleName(for: $0, names: names) })
            .subtracting([CaptureIngestSummary.fallbackVehicleName])
        guard named.count == 1, let name = named.first else { return nil }
        return "on \(name)"
    }

    /// The fields the island shows; updates that leave these unchanged are skipped.
    static func visiblyDiffers(_ a: NukeWorkAttributes.ContentState?, _ b: NukeWorkAttributes.ContentState?) -> Bool {
        a != b
    }
}

// MARK: - Latest frame (the photo inside the marble)

enum WorkLatestFrame {
    struct Frame: Equatable {
        let imageID: UUID
        let photo: UIImage?
        let caption: String?
        let mark: Mark?
    }

    /// The vehicle as its row names it, plus the identity artwork Postgres binds to it.
    struct Mark: Equatable {
        var year: Int?
        var makeName: String?
        var model: String?
        var art: [NukeWorkAttributes.ContentState.Mark] = []
    }

    /// Fallback when the row is unreadable: "1977 Chevrolet K5 Blazer" (get_analysis_stream's `vehicle`)
    /// → year 1977, make "Chevrolet", the rest as the model. No artwork.
    static func mark(_ vehicle: String?) -> Mark? {
        var words = (vehicle ?? "").split(whereSeparator: { $0.isWhitespace }).map(String.init)
        guard !words.isEmpty else { return nil }
        var m = Mark()
        if let y = Int(words[0]), (1885...2100).contains(y) { m.year = y; words.removeFirst() }
        if !words.isEmpty { m.makeName = words.removeFirst() }
        m.model = words.isEmpty ? nil : words.joined(separator: " ")
        return m
    }

    /// Year, make and model from the vehicle's own row (VehicleIdentity.modelName, so "Blazer" reads as
    /// the catalogued "K5 Blazer"), plus its bound artwork. nil when the row is not readable.
    static func vehicle(_ id: UUID) async -> Mark? {
        struct Row: Decodable { let year: Int?; let make: String?; let model: String?; let normalized_model: String? }
        guard let row: Row = try? await SupabaseService.client.from("vehicles")
            .select("year,make,model,normalized_model").eq("id", value: id).single().execute().value else { return nil }
        let model = VehicleIdentity.modelName(recorded: row.model, family: row.normalized_model, year: row.year, make: row.make ?? "")
        return Mark(year: row.year, makeName: row.make, model: model.isEmpty ? nil : model, art: await artwork(for: id))
    }

    /// One selected role from `vehicle_identity_artwork(vehicle_id)` → presentation.roles.
    struct ArtworkRole: Decodable {
        struct Selected: Decodable {
            struct Asset: Decodable { let asset_path: String?; let mime_type: String?; let width: Int?; let height: Int? }
            let asset: Asset?
        }
        let role: String
        let status: String?
        let selected: Selected?
    }
    struct ArtworkAnswer: Decodable {
        struct Presentation: Decodable { let roles: [ArtworkRole]? }
        let presentation: Presentation?
    }

    /// The vehicle's bound identity cuts as inline masks, model first, then year, then make, within
    /// `markByteBudget`. Postgres decides which cut belongs to the vehicle; nothing here picks art.
    /// Only raster cuts (PNG) are drawn; a vehicle with none bound gets [] (its type shows instead).
    static func artwork(for vehicleID: UUID) async -> [NukeWorkAttributes.ContentState.Mark] {
        struct P: Encodable { let p_vehicle_id: UUID }
        guard let answer: ArtworkAnswer = try? await SupabaseService.client
            .rpc("vehicle_identity_artwork", params: P(p_vehicle_id: vehicleID)).execute().value else { return [] }
        let order = ["model", "year", "make"]
        let roles = (answer.presentation?.roles ?? [])
            .filter { $0.status == "selected" && $0.selected?.asset?.mime_type == "image/png" }
            .sorted { (order.firstIndex(of: $0.role) ?? 9) < (order.firstIndex(of: $1.role) ?? 9) }
        var out: [NukeWorkAttributes.ContentState.Mark] = []
        var spent = 0
        for role in roles {
            guard let path = role.selected?.asset?.asset_path, path.hasPrefix("/stacks/makes/"),
                  let url = URL(string: "https://nuke.ag" + path),
                  let cut = await image(from: url)?.cgImage,
                  let mark = maskMark(cut, role: role.role, budget: NukeWorkAttributes.ContentState.markByteBudget - spent)
            else { continue }
            spent += mark.mask.count
            out.append(mark)
        }
        return out
    }

    /// The cut's coverage as a gray PNG (white = ink) at island height, coverage quantized to four
    /// levels so it compresses; tried at 26, 22 then 18 px until it fits `budget` bytes.
    static func maskMark(_ cut: CGImage, role: String, budget: Int) -> NukeWorkAttributes.ContentState.Mark? {
        guard cut.width > 0, cut.height > 0, budget > 0 else { return nil }
        let aspect = Double(cut.width) / Double(cut.height)
        for h in [26, 22, 18] {
            let w = max(1, Int((aspect * Double(h)).rounded()))
            guard let alpha = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                        space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue)
            else { return nil }
            alpha.interpolationQuality = .high
            alpha.draw(cut, in: CGRect(x: 0, y: 0, width: w, height: h))
            guard let buf = alpha.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
            for i in 0..<(alpha.bytesPerRow * h) { buf[i] = UInt8((Int(buf[i]) + 42) / 85 * 85) }
            guard let coverage = alpha.makeImage(),
                  let gray = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                       space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
            else { return nil }
            gray.clip(to: CGRect(x: 0, y: 0, width: w, height: h), mask: coverage)
            gray.setFillColor(gray: 1, alpha: 1)
            gray.fill(CGRect(x: 0, y: 0, width: w, height: h))
            guard let image = gray.makeImage(), let png = UIImage(cgImage: image).pngData() else { return nil }
            if png.count <= budget { return .init(role: role, mask: png, aspect: aspect) }
        }
        return nil
    }

    /// "engine_bay" → "Engine bay". nil for an empty word.
    static func caption(scene: String?) -> String? {
        guard let scene, !scene.isEmpty else { return nil }
        let words = scene.replacingOccurrences(of: "_", with: " ").replacingOccurrences(of: "-", with: " ")
            .trimmingCharacters(in: .whitespaces).lowercased()
        guard let first = words.first else { return nil }
        return first.uppercased() + words.dropFirst()
    }

    private static let iso: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    /// The newest frame the server read since `since`, or nil when none has landed (or the read failed).
    static func fetch(since: Date, after known: UUID?) async -> Frame? {
        struct P: Encodable { let p_since: String; let p_limit: Int }
        do {
            let rows: [AnalysisStreamRow] = try await SupabaseService.client
                .rpc("get_analysis_stream", params: P(p_since: iso.string(from: since), p_limit: 3))
                .execute().value
            guard let newest = rows.max(by: { $0.landed_at < $1.landed_at }) else { return nil }
            if newest.image_id == known { return nil }
            let photo = await image(from: NukeImage.thumb(newest.thumbnail_url ?? newest.image_url, width: 320, quality: 75))
            var onVehicle: Mark? = nil
            if let id = newest.vehicle_id { onVehicle = await Self.vehicle(id) }
            if onVehicle == nil { onVehicle = mark(newest.vehicle) }
            return Frame(imageID: newest.image_id, photo: photo, caption: caption(scene: newest.scene_type),
                         mark: onVehicle)
        } catch {
            NSLog("NukeCapture live activity frame read failed: %@", String(describing: error))
            return nil
        }
    }

    static func image(from url: URL?) async -> UIImage? {
        guard let url, let (data, _) = try? await URLSession.shared.data(from: url) else { return nil }
        return UIImage(data: data)
    }

    /// A square JPEG small enough to ride inside the activity state (≤ `cap` bytes), or nil.
    static func tinyJPEG(_ image: UIImage?, cap: Int = NukeWorkAttributes.ContentState.photoByteCap) -> Data? {
        guard let image else { return nil }
        for (side, quality) in [(96.0, 0.5), (88.0, 0.42), (80.0, 0.36), (72.0, 0.32), (64.0, 0.3), (56.0, 0.28)] {
            let format = UIGraphicsImageRendererFormat.default()
            format.scale = 1
            let square = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { _ in
                let k = max(side / image.size.width, side / image.size.height)
                let w = image.size.width * k, h = image.size.height * k
                image.draw(in: CGRect(x: (side - w) / 2, y: (side - h) / 2, width: w, height: h))
            }
            if let jpeg = square.jpegData(compressionQuality: quality),
               jpeg.count <= cap { return jpeg }
        }
        return nil
    }
}

// MARK: - Controller

@MainActor
final class WorkLiveActivityController {
    static let shared = WorkLiveActivityController()

    /// At most one ActivityKit update per this interval; the latest state is sent at the end of it.
    static let minUpdateInterval: TimeInterval = 3
    /// Work must stay gone this long before the activity ends (avoids flapping between phases).
    static let endGrace: TimeInterval = 10
    /// How long the final "Done" frame stays on the Lock Screen.
    static let doneLinger: TimeInterval = 2 * 60
    /// If the app stops updating (suspended), the system marks the activity stale after this.
    static let staleAfter: TimeInterval = 10 * 60
    /// Re-evaluate on a clock too, so a row that stalls ends the activity without a new event.
    static let tick: TimeInterval = 30
    /// While the app runs, the marble's highlight takes one step this often (the float).
    static let beatInterval: TimeInterval = 4
    /// How often to ask for the newest photo the server read.
    static let frameInterval: TimeInterval = 15

    private weak var store: CaptureIngestStore?
    private var cancellables: Set<AnyCancellable> = []
    private var activity: Activity<NukeWorkAttributes>?
    private var runSince: Date?
    private var lastSent: NukeWorkAttributes.ContentState?
    private var lastSentAt: Date = .distantPast
    private var pendingUpdate: Task<Void, Never>?
    private var pendingEnd: Task<Void, Never>?
    private var ticker: Task<Void, Never>?
    private var firstReadDone = false
    private var beat = 0
    private var beater: Task<Void, Never>?
    private var framePoller: Task<Void, Never>?
    private var frame: WorkLatestFrame.Frame?
    /// Which way is down across the screen, as the phone last reported it (nil: no reading, as on the
    /// simulator or under Low Power Mode). Sent with every update; a tip of `NukeWorkTilt.minChange` or
    /// more sends one of its own.
    private var tilt: NukeWorkTilt.Reading?
    private var tiltSent: NukeWorkTilt.Reading?
    private var tiltSentAt: Date = .distantPast
    private var readingTilt = false
    /// Copies the frame's photo, words and vehicle marks into a state about to be shown.
    private func dress(_ state: inout NukeWorkAttributes.ContentState) {
        state.photo = currentPhoto()
        state.caption = frame?.caption
        let m = frame?.mark
        state.year = m?.year
        state.makeName = m?.makeName
        state.model = m?.model
        state.marks = (m?.art.isEmpty ?? true) ? nil : m?.art
    }

    /// The current photo, already shrunk for the activity state.
    private var photoCache: (imageID: UUID?, data: Data?)?

    private init() {}

    /// True when the user (or the system) allows Live Activities for Nuke.
    var activitiesEnabled: Bool { ActivityAuthorizationInfo().areActivitiesEnabled }

    /// Start following work for the signed-in account. Safe to call again with the same store.
    func attach(store: CaptureIngestStore) {
        if self.store === store, !cancellables.isEmpty { return }
        detachObservers()
        self.store = store
        adoptOrphans()
        let sync = SyncEngine.shared, uploader = BackgroundUploader.shared
        // objectWillChange fires before the value lands; hop a runloop turn and coalesce.
        Publishers.MergeMany(store.objectWillChange.map { _ in () }.eraseToAnyPublisher(),
                             sync.objectWillChange.map { _ in () }.eraseToAnyPublisher(),
                             uploader.objectWillChange.map { _ in () }.eraseToAnyPublisher())
            .debounce(for: .milliseconds(400), scheduler: DispatchQueue.main)
            .sink { [weak self] in MainActor.assumeIsolated { self?.evaluate() } }
            .store(in: &cancellables)
        // Suspended, the app cannot move the marble or the photo: end rather than freeze, unless the
        // phone itself is still sending (that work continues and is what the activity reports).
        NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.enteredBackground() } }
            .store(in: &cancellables)
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(Self.tick))
                self?.evaluate()
            }
        }
        // The store seeds asynchronously; give the first read a moment before judging orphans.
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(8))
            self?.firstReadDone = true
            self?.evaluate()
        }
        evaluate()
    }

    /// Sign-out / account change: stop following and end whatever is showing.
    func detach() {
        detachObservers()
        store = nil
        Task { await endAll(immediately: true) }
    }

    private func detachObservers() {
        cancellables.removeAll()
        ticker?.cancel(); ticker = nil
        stopMotion()
        pendingUpdate?.cancel(); pendingUpdate = nil
        pendingEnd?.cancel(); pendingEnd = nil
        firstReadDone = false
    }

    /// Activities a previous process left running: keep at most one (re-judged once the first read
    /// lands), end the rest now.
    private func adoptOrphans() {
        let existing = Activity<NukeWorkAttributes>.activities
        guard activity == nil else { return }
        activity = existing.first
        lastSent = existing.first?.content.state
        for extra in existing.dropFirst() {
            Task { await extra.end(nil, dismissalPolicy: .immediate) }
        }
    }

    private func uploads() -> WorkLiveProgress.Uploads {
        let sync = SyncEngine.shared, uploader = BackgroundUploader.shared
        let owed = max(sync.backfillRemaining, uploader.queuedCount + uploader.inFlightCount)
        return .init(sending: sync.isSyncing || uploader.inFlightCount > 0,
                     owed: owed, perMinute: sync.uploadsPerMinute,
                     held: sync.isPaused || sync.thermalHold)
    }

    /// `forTilt`: the phone was tipped; the update may go out after `NukeWorkTilt.minInterval`, not the usual wait.
    func evaluate(now: Date = Date(), forTilt: Bool = false) {
        guard let store else { return }
        let next = WorkLiveProgress.state(rows: store.rows, names: store.vehicleNames,
                                          uploads: uploads(), since: runSince, now: now)
        if var next {
            pendingEnd?.cancel(); pendingEnd = nil
            if runSince == nil {
                runSince = WorkLiveProgress.runStart(store.rows, now: now) ?? now
            }
            startMotion()
            dress(&next)
            next.beat = beat
            next.tiltX = tilt?.x
            next.tiltY = tilt?.y
            show(next, minInterval: forTilt ? NukeWorkTilt.minInterval : Self.minUpdateInterval)
        } else if activity != nil || runSince != nil {
            // Orphan from an earlier launch: wait for the first read before ending it.
            if !firstReadDone && lastSentAt == .distantPast { return }
            scheduleEnd()
        }
    }

    // MARK: Motion and the photo

    private func currentPhoto() -> Data? {
        if let c = photoCache, c.imageID == frame?.imageID { return c.data }
        let markBytes = frame?.mark?.art.reduce(0) { $0 + $1.mask.count } ?? 0
        let cap = min(NukeWorkAttributes.ContentState.photoByteCap,
                      NukeWorkAttributes.ContentState.inlineByteCap - markBytes)
        let data = WorkLatestFrame.tinyJPEG(frame?.photo, cap: cap)
        photoCache = (frame?.imageID, data)
        return data
    }

    private func startMotion() {
        if beater == nil {
            beater = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(Self.beatInterval))
                    guard let self, !Task.isCancelled else { return }
                    guard UIApplication.shared.applicationState == .active else { continue }
                    self.beat &+= 1
                    self.evaluate()
                }
            }
        }
        // The tilt is read only while an activity is showing it.
        if !readingTilt, activity != nil {
            readingTilt = true
            FoilLight.shared.attachTilt { [weak self] x, y in self?.tilted(x: x, y: y) }
        }
        if framePoller == nil {
            framePoller = Task { [weak self] in
                while !Task.isCancelled {
                    guard let self else { return }
                    if let since = self.runSince, UIApplication.shared.applicationState != .background,
                       let fresh = await WorkLatestFrame.fetch(since: since.addingTimeInterval(-60), after: self.frame?.imageID) {
                        self.frame = fresh
                        self.evaluate()
                    }
                    try? await Task.sleep(for: .seconds(Self.frameInterval))
                }
            }
        }
    }

    private func stopMotion() {
        beater?.cancel(); beater = nil
        framePoller?.cancel(); framePoller = nil
        if readingTilt {
            readingTilt = false
            FoilLight.shared.detachTilt()
        }
        tilt = nil
        tiltSent = nil
        tiltSentAt = .distantPast
    }

    /// The phone moved. Keep the reading for the next update, and send one now when it was tipped far enough.
    private func tilted(x: Double, y: Double, now: Date = Date()) {
        let reading = NukeWorkTilt.reading(x: x, y: y)
        guard reading != tilt else { return }
        tilt = reading
        guard activity != nil, UIApplication.shared.applicationState == .active,
              NukeWorkTilt.shouldSend(last: tiltSent, lastAt: tiltSentAt, now: reading, at: now) else { return }
        evaluate(now: now, forTilt: true)
    }

    private func enteredBackground() {
        guard activity != nil, !(uploads().sending && !uploads().held) else { return }
        pendingEnd?.cancel(); pendingEnd = nil
        Task { await finish(dismissal: .immediate) }
    }

    // MARK: Start / update (throttled)

    private func show(_ state: NukeWorkAttributes.ContentState, minInterval: TimeInterval = WorkLiveActivityController.minUpdateInterval) {
        guard activity != nil || activitiesEnabled else { return }
        pendingUpdate?.cancel(); pendingUpdate = nil
        guard WorkLiveProgress.visiblyDiffers(lastSent, state) || activity == nil else { return }
        let wait = minInterval - Date().timeIntervalSince(lastSentAt)
        if wait <= 0 {
            send(state)
        } else {
            pendingUpdate = Task { [weak self] in
                try? await Task.sleep(for: .seconds(wait))
                guard !Task.isCancelled else { return }
                self?.send(state)
            }
        }
    }

    private func send(_ state: NukeWorkAttributes.ContentState) {
        lastSent = state
        lastSentAt = Date()
        if let x = state.tiltX, let y = state.tiltY {
            tiltSent = NukeWorkTilt.Reading(x: x, y: y)
            tiltSentAt = lastSentAt
        }
        let content = ActivityContent(state: state, staleDate: Date().addingTimeInterval(Self.staleAfter))
        if let activity, activity.activityState == .active || activity.activityState == .stale {
            Task { await activity.update(content) }
            return
        }
        // The old one was dismissed by the user or ended by the system: start a fresh one.
        activity = nil
        do {
            activity = try Activity.request(attributes: NukeWorkAttributes(), content: content, pushType: nil)
        } catch {
            // Starting is refused in the background and when the user switched Live Activities off.
            NSLog("NukeCapture live activity not started: %@", String(describing: error))
        }
    }

    // MARK: End

    private func scheduleEnd() {
        guard pendingEnd == nil else { return }
        pendingEnd = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.endGrace))
            guard !Task.isCancelled else { return }
            await self?.finish()
        }
    }

    private func finish(dismissal: ActivityUIDismissalPolicy? = nil) async {
        pendingEnd = nil
        pendingUpdate?.cancel(); pendingUpdate = nil
        stopMotion()
        let rows = store?.rows ?? []
        var done = WorkLiveProgress.doneState(rows: rows, since: runSince, last: lastSent)
        dress(&done)
        runSince = nil
        lastSent = nil
        lastSentAt = .distantPast
        frame = nil
        photoCache = nil
        guard let activity else { return }
        self.activity = nil
        let content = ActivityContent(state: done, staleDate: nil)
        await activity.end(content, dismissalPolicy: dismissal ?? .after(Date().addingTimeInterval(Self.doneLinger)))
        // Anything else of ours still around (a second process's request) goes too.
        for other in Activity<NukeWorkAttributes>.activities where other.id != activity.id {
            await other.end(nil, dismissalPolicy: .immediate)
        }
    }

    private func endAll(immediately: Bool) async {
        stopMotion()
        frame = nil
        activity = nil
        runSince = nil
        lastSent = nil
        lastSentAt = .distantPast
        for a in Activity<NukeWorkAttributes>.activities {
            await a.end(nil, dismissalPolicy: immediately ? .immediate : .default)
        }
    }
}

// MARK: - Debug sample (simulator check of the island's look)

#if DEBUG
/// `NUKE_DEBUG_WORK_ACTIVITY=analyzing|done` starts the activity with a fixed state and drifts it, so
/// the island and Lock Screen can be looked at without real work. `NUKE_DEBUG_WORK_ACTIVITY_THUMB` is
/// an image URL for the photo inside the marble. The simulator has no motion sensor:
/// `NUKE_DEBUG_WORK_ACTIVITY_TILT=x,y` (each -1...1) stands in for the phone's tilt, and
/// `NUKE_DEBUG_WORK_ACTIVITY_BEAT=n` starts the marble at that beat.
@MainActor
enum WorkLiveActivitySample {
    static func startIfAsked() {
        let env = ProcessInfo.processInfo.environment
        guard let mode = env["NUKE_DEBUG_WORK_ACTIVITY"] else { return }
        Task { @MainActor in
            for a in Activity<NukeWorkAttributes>.activities { await a.end(nil, dismissalPolicy: .immediate) }
            let photo = await WorkLatestFrame.image(from: env["NUKE_DEBUG_WORK_ACTIVITY_THUMB"].flatMap(URL.init(string:)))
            var state = NukeWorkAttributes.ContentState(phase: mode == "done" ? .done : .analyzing, completed: 3, total: 17,
                                                        toUpload: 0, failed: 0, etaMinutes: nil, detail: "on 1977 Blazer K5")
            state.caption = "Engine bay"
            // A real vehicle id: its artwork comes from Postgres exactly as in a real run.
            var m: WorkLatestFrame.Mark? = nil
            if let id = env["NUKE_DEBUG_WORK_ACTIVITY_VEHICLE_ID"].flatMap(UUID.init(uuidString:)) {
                m = await WorkLatestFrame.vehicle(id)
            }
            let art = m?.art ?? []
            state.year = m?.year; state.makeName = m?.makeName; state.model = m?.model
            state.marks = art.isEmpty ? nil : art
            let markBytes = art.reduce(0) { $0 + $1.mask.count }
            state.photo = WorkLatestFrame.tinyJPEG(photo, cap: min(NukeWorkAttributes.ContentState.photoByteCap,
                                                                   NukeWorkAttributes.ContentState.inlineByteCap - markBytes))
            if let encoded = try? JSONEncoder().encode(state) { NSLog("NukeCapture debug activity state %d bytes", encoded.count) }
            state.detail = nil
            state.beat = env["NUKE_DEBUG_WORK_ACTIVITY_BEAT"].flatMap(Int.init) ?? 0
            let tilt = (env["NUKE_DEBUG_WORK_ACTIVITY_TILT"] ?? "").split(separator: ",").compactMap { Double($0) }
            if tilt.count == 2 {
                let reading = NukeWorkTilt.reading(x: tilt[0], y: tilt[1])
                state.tiltX = reading.x
                state.tiltY = reading.y
            }
            guard let activity = try? Activity.request(attributes: NukeWorkAttributes(),
                                                       content: .init(state: state, staleDate: nil), pushType: nil) else {
                NSLog("NukeCapture debug activity refused"); return
            }
            while true {
                try? await Task.sleep(for: .seconds(WorkLiveActivityController.beatInterval))
                state.beat = (state.beat ?? 0) + 1
                await activity.update(.init(state: state, staleDate: nil))
            }
        }
    }
}
#endif

// MARK: - Deep link

/// The Live Activity's tap lands here: MainTabView presents the per-photo list.
@MainActor
final class WorkProgressRoute: ObservableObject {
    static let shared = WorkProgressRoute()
    @Published var showList = false

    static func handles(_ url: URL) -> Bool {
        url.scheme == NukeWorkFormat.deepLink.scheme && url.host == NukeWorkFormat.deepLinkHost
    }
}
