// TodayView.swift — the ENGINE (was "Today"). The engine room, not a daily feed.
//
// Why the rename: "Today" was the cloud-relay paradigm's window — watch every photo
// ship to the cloud and get analyzed there. In the local-first model (the library
// lives on-device, the agent reads it locally, pixels escalate only on the owner's
// say-so) that framing is obsolete, and a tab named "Today" that reads 0 most days is
// a lie. Its real, honest job is two things:
//   • the WORKLIGHT — the agent reading your photos, live (LiveAnalysisStream + the
//     on-device T0 reads). Motion = trust; this is the part that's actually alive.
//   • the WORKBENCH — the operator's tools (sync, analyze, repair, confirm). The
//     reason the tab earns its keep: a home to develop and run capabilities.
// The record itself (day-stories, understood days) lives in Profile / the day receipt,
// not here. The struct name stays TodayView to avoid a churny rename. The tab is now "Work"
// (WorkConsoleView), which embeds CaptureSections as its Capture section.

import SwiftUI
import Photos

struct TodayView: View {
    @State private var showAccount = false

    var body: some View {
        NavigationStack {
            List {
                CaptureSections()
            }
            .navigationTitle("Engine")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showAccount = true
                    } label: {
                        Image(systemName: "person.circle")
                    }
                    .accessibilityLabel("Account")
                }
            }
            .sheet(isPresented: $showAccount) {
                AccountView()
            }
            .refreshable {
                await CaptureSections.syncNow()
            }
        }
    }
}

/// The Engine's sections (metrics, live analysis, garage, T0 strip, Tools), embeddable in any
/// List: TodayView hosts them alone, and the Work tab hosts them as its Capture section.
struct CaptureSections: View {
    @ObservedObject private var engine = SyncEngine.shared
    @ObservedObject private var attribution = AttributionEngine.shared
    @ObservedObject private var uploader = BackgroundUploader.shared
    @ObservedObject private var sharing = PhotoSharing.shared
    private var tools: Set<CaptureTools.Control> { CaptureTools.controls(sharing.state) }

    var body: some View {
        // ── Errors / permission banner ──
        if engine.authorizationDenied, tools.contains(.accessBanner) {
            Section {
                Label(
                    "Photos access is off. Enable it in Settings → Privacy & Security → Photos → Nuke.",
                    systemImage: "exclamationmark.triangle"
                )
                .font(.footnote)
                .foregroundStyle(.orange)
            }
        }
        if let problem = engine.authProblem {
            Section {
                Label(problem, systemImage: "person.crop.circle.badge.exclamationmark")
                    .font(.footnote)
                    .foregroundStyle(.orange)
            }
        }
        if let summary = engine.lastPassSummary {
            Section {
                Text("Last pass: \(summary).")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        Section {
            NavigationLink("Recent photo deliveries") { RecentCaptureHistory() }
                .accessibilityIdentifier("capture.recentDeliveries")
            if tools.contains(.filterDecisions) {
                NavigationLink("Photo filter decisions") { VisionDecisionCountsView() }
                    .font(.footnote)
            }
        }
        // ── On the record · the same ledger the website shows at /capture/ledger, in the same words ──
        Section {
            CaptureLedgerSummaryRow()
        } header: {
            Text("On the record, last 30 days")
        } footer: {
            Text("What landed on a vehicle, what is held or waiting, and what this phone skipped. The website's Capture ledger reads the same record.")
                .font(.caption2).foregroundStyle(.secondary)
        }
        // ── Uploads · what left the phone and what is still landing ──
        // Every number is the engine's own counter (queued = staged for the background session,
        // landing = the transfer iOS is carrying, landed = rows inserted today).
        if uploader.queuedCount > 0 || uploader.inFlightCount > 0 || uploader.landedToday > 0 || uploader.lastError != nil {
            Section {
                Text("\(uploader.landedToday) landed today · \(uploader.inFlightCount) landing · \(uploader.queuedCount) queued")
                    .font(.footnote).foregroundStyle(.secondary)
                if let error = uploader.lastError {
                    Text("Last upload problem: \(error)").font(.caption2).foregroundStyle(.secondary)
                }
            } header: {
                Text("Uploads")
            } footer: {
                Text("A queued photo keeps uploading after you leave the app; its record lands when the bytes do.")
                    .font(.caption2).foregroundStyle(.secondary)
            }
        }
        if engine.gaveUpCount > 0 {
            Section {
                Text("\(engine.gaveUpCount) photos failed three times on their own and stopped retrying. The last error: \(engine.lastError ?? "not recorded").")
                    .font(.footnote).foregroundStyle(.secondary)
                Button("Retry \(engine.gaveUpCount) photos") { Task { await engine.retryGaveUp() } }
                    .disabled(engine.isSyncing || engine.isPaused || engine.authorizationDenied)
            } footer: {
                Text("Network, server and storage-quota failures no longer count against a photo; only its own failures do.")
                    .font(.caption2).foregroundStyle(.secondary)
            }
        }
        if let error = engine.backfillError, engine.backfillRemaining > 0 {
            Section {
                Text(error).font(.footnote).foregroundStyle(.secondary)
                Button("Retry uploads") { Task { await Self.syncNow() } }
                    .disabled(engine.isSyncing || engine.isPaused || engine.authorizationDenied)
            }
        }

        // ── Live metrics strip ──
        Section {
            LiveMetricsStrip(engine: engine, showsSync: tools.contains(.syncState))
                .listRowInsets(EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16))
                .listRowBackground(Color.clear)
        }

        // ── Live analysis · the pipeline on the wire ──
        // The ENGINE worklight: each frame's DEEP verdict landing in
        // realtime (get_analysis_stream), newest first — the data itself
        // streaming, not a progress bar. Tap a frame → its evidence (the
        // same rail the ANALYZED grid drills to). Self-loading.
        if let uid = SupabaseService.currentUserId {
            LiveAnalysisStream(userId: uid)
        }

        // ── Your garage ── Today opens onto the owner's actual record,
        // not just relay counters. Self-loading; renders nothing if empty.
        if let uid = SupabaseService.currentUserId {
            GarageStrip(userId: uid)
        }

        // ── Just read · on-device (T0) ──
        // The live capture demo: a frame shot at the site is read on-device
        // (Apple Vision) the instant it uploads — the detection lands here
        // in seconds, no network. A DETECTION (a label), not confirmed work.
        if !engine.liveT0Atoms.isEmpty {
            Section {
                LiveT0Strip(atoms: engine.liveT0Atoms)
                    .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
            } header: {
                Label("Just spotted", systemImage: "wand.and.stars")
            } footer: {
                Text("Spotted on this phone. A guess until you confirm it.")
                    .font(.caption2).foregroundStyle(.secondary)
            }
        }

        // Pulled from the Engine on purpose:
        //  • UnderstandingPanel — its "latest understood" day-stories are the
        //    RECORD, not the live moment (and rendered 12 days stale here). They
        //    belong in the day receipt / Profile, where a record is read.
        //  • Recent uploads — it surfaced personal photos (a newborn) the
        //    backfill is shipping to the cloud. Hiding the strip doesn't un-ship
        //    them; the real fix is the upload gate (the backfill must respect the
        //    local-first site/ownership gate, not brute-force the whole library).
        //    That's an ownership decision (what leaves the device) — Skylar's call.

        // ── Tools · the workbench ── the operator levers. This is the honest
        // reason the Engine tab earns its place: a home to develop + run tools.
        Section {
            if tools.contains(.syncNow) {
                Button {
                    Task { await Self.syncNow() }
                } label: {
                    Label("Sync Now", systemImage: "arrow.triangle.2.circlepath")
                }
                .disabled(engine.isSyncing || engine.isPaused)
            }

            // Analyze Today — user-triggered on-device attribution run
            // (the tuning surface: the owner decides when to route the
            // day's photos home). On-device, free, no Mac, no GPU.
            if tools.contains(.analyzeToday) {
                Button {
                    Task { await attribution.run() }
                } label: {
                    if attribution.isRunning, attribution.progress.total > 0 {
                        Label("Analyzing \(attribution.progress.done)/\(attribution.progress.total)…",
                              systemImage: "wand.and.stars")
                    } else {
                        Label("Analyze Today", systemImage: "wand.and.stars")
                    }
                }
                .disabled(attribution.isRunning)
            }

            // Update only the date on an exact file. Location stays as submitted.
            if tools.contains(.repairDates) {
                Button {
                    Task { await engine.reconcileLibrary() }
                } label: {
                    if engine.isReconciling {
                        Label(engine.reconcileStatus.isEmpty ? "Repairing…" : engine.reconcileStatus,
                              systemImage: "calendar.badge.clock")
                    } else {
                        Label("Repair photo dates", systemImage: "calendar.badge.clock")
                    }
                }
                .disabled(engine.isReconciling)
                if !engine.isReconciling, !engine.reconcileStatus.isEmpty {
                    Text(engine.reconcileStatus).font(.caption).foregroundStyle(.secondary)
                }
            }

            // Confirm sessions — the backlog sweep: one tap routes a day's
            // photos to a vehicle (handles VIN-less + new-vehicle cases).
            NavigationLink {
                SessionConfirmView()
            } label: {
                Label("Confirm sessions", systemImage: "checklist")
            }

            // Tier 3 → 4: the day-journal sign surface, promoted to a
            // direct entry (it was buried a level under Confirm sessions).
            NavigationLink {
                WorkDaySignView()
            } label: {
                Label("Confirm your days", systemImage: "checkmark.seal")
            }

            // Pause toggle — secondary; the big numbers are the hero. Shown only where it switches something.
            if tools.contains(.uploads) {
                Toggle("Uploads", isOn: Binding(
                    get: { !engine.isPaused },
                    set: { engine.setPaused(!$0) }
                ))
            }
        } header: {
            Label("Tools", systemImage: "wrench.and.screwdriver")
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                // What leaves the phone, for this account (CaptureTools.footer)
                Text(CaptureTools.footer(sharing.state, notSent: engine.totalSkippedOffShop))
                    .accessibilityIdentifier("capture.tools.footer")
                if let s = attribution.lastSummary {
                    Text(s)   // what the last Analyze Today run routed
                }
                // A cowl tag read without a VIN/serial read: no profile until the plate is photographed.
                ForEach(attribution.pendingIdentifiers, id: \.context.imageIDs) { pending in
                    Text(pending.line)
                }
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
        }
    }

    static func syncNow() async {
        let engine = SyncEngine.shared
        await engine.sync(trigger: .person)
        await engine.resumeBackfillIfNeeded()
    }
}

// ─── Understanding: the mesh growing (BUILD_2 §G14) ─────────────────────────────
//
// The owner's whole record being understood — fed by get_user_understanding over
// work_sessions (the day rollup is the analysis unit; sum(image_count) is the fast
// frames proxy). Two counters tick up via .numericText as the engine lands days,
// and the latest understood days stream in, each drilling to its day receipt. A
// 30s poll loop makes the accretion visible while the screen is open.

/// get_user_understanding(p_user_id) → jsonb (scalar) → PostgREST array-wraps it,
/// so decode [UserUnderstanding] and take .first (same pattern as the day receipt).
struct UserUnderstanding: Decodable {
    let is_owner_view: Bool?
    let days_understood: Int
    let frames_understood: Int
    let days_today: Int
    let latest: [Day]

    struct Day: Decodable, Identifiable {
        let date: String          // "yyyy-MM-dd" — drills to DayReceiptView
        let vehicle_id: UUID?
        let make: String?
        let model: String?
        let frames: Int?
        let title: String?        // the day's classification (work_type)
        let story: String?        // work_description — the detective's day narrative
        let minutes: Int?

        var id: String { date + (vehicle_id?.uuidString ?? "") }
        var vehicleTitle: String {
            let parts = [make, model].compactMap { $0 }.filter { !$0.isEmpty }
            return parts.isEmpty ? "VEHICLE" : parts.joined(separator: " ").uppercased()
        }
    }
}

private struct UnderstandingPanel: View {
    let userId: String
    @State private var u: UserUnderstanding?
    @State private var loadError = false   // a failed fetch ≠ "still reading the record"

    var body: some View {
        Group {
            Section {
                if let u {
                    HStack(spacing: 0) {
                        MetricCell(
                            label: "DAYS UNDERSTOOD",
                            value: "\(u.days_understood)",
                            caption: u.days_today > 0 ? "+\(u.days_today) today" : nil
                        )
                        Divider().frame(height: 44)
                        MetricCell(label: "FRAMES", value: "\(u.frames_understood)")
                    }
                    .listRowInsets(EdgeInsets(top: 12, leading: 16, bottom: 8, trailing: 16))
                    .listRowBackground(Color.clear)
                } else if loadError {
                    // The fetch failed — don't sit on "Reading the record…" forever.
                    HStack(spacing: 8) {
                        Label("Couldn't load", systemImage: "exclamationmark.triangle")
                            .font(.caption2).foregroundStyle(.secondary)
                        Spacer()
                        Button("Retry") { Task { await fetch() } }
                            .font(.caption2)
                    }
                    .listRowBackground(Color.clear)
                } else {
                    HStack(spacing: 8) {
                        ProgressView().scaleEffect(0.7)
                        Text("Sorting your photos…")
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                    .listRowBackground(Color.clear)
                }
            } header: {
                Text("What we found")
            } footer: {
                Text("Your photos are being sorted into vehicles and jobs.")
                    .font(.caption2).foregroundStyle(.secondary)
            }

            if let u, !u.latest.isEmpty {
                Section("Recently sorted") {
                    ForEach(u.latest) { day in
                        NavigationLink {
                            DayReceiptView(userId: userId, date: day.date)
                        } label: {
                            row(day)
                        }
                    }
                }
            }
        }
        .task(id: userId) { await poll() }
    }

    @ViewBuilder private func row(_ d: UserUnderstanding.Day) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            // The story leads — the detective's read of the day. A day not yet
            // narrated falls back to its vehicle + classification.
            if let story = d.story, !story.isEmpty {
                Text(story)
                    .font(.footnote)
                    .foregroundStyle(Color.primary)
                    .lineLimit(3)
            } else {
                Text(d.vehicleTitle)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Color.primary)
                    .lineLimit(1)
                if let title = d.title, !title.isEmpty {
                    Text(title)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            // Structured footer: vehicle · N frames · date.
            HStack(spacing: 6) {
                Text(d.vehicleTitle).lineLimit(1)
                Text("·")
                Text("\(d.frames ?? 0) frames")
                Text("·")
                Text(d.date)
                Spacer(minLength: 0)
            }
            .font(.caption2).monospacedDigit()
            .foregroundStyle(.tertiary)
        }
        .padding(.vertical, 3)
    }

    /// Poll every 30s while the screen is open — the burn-all lands ~5 frames/min,
    /// so the counters climb and new rows appear in front of the owner.
    private func poll() async {
        while !Task.isCancelled {
            if UIApplication.shared.applicationState == .active { await fetch() }
            try? await Task.sleep(for: .seconds(30))
        }
    }

    private func fetch() async {
        loadError = false
        do {
            // get_user_understanding RETURNS jsonb (scalar) — PostgREST returns a
            // bare OBJECT body ({"latest":[...]}), NOT an array. Decoding
            // [UserUnderstanding] (the old code) silently failed every time, so the
            // panel was stuck on "Reading the record…" forever. Decode the object.
            let row: UserUnderstanding = try await SupabaseService.client
                .rpc("get_user_understanding", params: ["p_user_id": userId])
                .execute()
                .value
            withAnimation(.easeInOut(duration: 0.4)) { u = row }
        } catch {
            // Only surface the failure when we have nothing yet — a failed REFRESH
            // mustn't wipe metrics already on screen (the if-let-u branch wins).
            if u == nil { loadError = true }
            NSLog("NukeCapture understanding fetch failed: %@", String(describing: error))
        }
    }
}

// ─── Live metrics strip ───────────────────────────────────────────────────────

/// The funnel: local LIBRARY/RELEVANT (ignition scan) over the server record
/// UPLOADED/DAYS/TODAY (get_user_capture_stats). The whole block taps to the
/// on-device day-by-day record (LibraryDaysView) — built from LocalStore, renders
/// with the network OFF. The old ANALYZED cell drilled into AnalyzedPhotosView; that
/// analyze pipeline is deprecated/halted, and because it was the ONLY NavigationLink
/// in this single List row, a tap anywhere in the strip fired it (the "everything
/// pushes to analyzed" bug). Removed — the tap now goes to the live local record.
private struct LiveMetricsStrip: View {
    @ObservedObject var engine: SyncEngine
    /// The queued-uploads and last-sync lines: sync's own state, nothing to say where sync never runs.
    var showsSync = true
    @State private var showDays = false

    /// The funnel numbers — pure display; the tap target is owned by the caller below.
    @ViewBuilder private var metricsFunnel: some View {
        VStack(spacing: 14) {
            // The owner's own library, organized (C2): LIBRARY = whole on-device count
            // from the ignition scan; RELEVANT = the confirmed at-site set.
            if engine.libraryTotal > 0 {
                HStack(spacing: 0) {
                    MetricCell(label: "LIBRARY", value: "\(engine.libraryTotal)")
                    Divider().frame(height: 44)
                    MetricCell(label: "RELEVANT", value: "\(engine.relevantTotal)")
                }
            }
            // Server truth. Until the first load lands (~9s cold) cells read "…", never
            // a fake "0" (a 0 reads as a dead, empty record — it isn't).
            HStack(spacing: 0) {
                MetricCell(label: "UPLOADED", value: stat(engine.serverStats.total_images))
                Divider().frame(height: 44)
                MetricCell(label: "DAYS", value: stat(engine.serverStats.contribution_days))
                Divider().frame(height: 44)
                MetricCell(label: "TODAY", value: stat(engine.serverStats.uploaded_today))
            }
        }
    }

    /// Honest ETA — only a measured rate produces a time; otherwise "estimating…"
    /// rather than an invented number (C4: every number real).
    static func etaLine(remaining: Int, perMinute: Double) -> String {
        guard perMinute > 0 else {
            return "Uploading \(remaining) from this device… (estimating…)"
        }
        let mins = Double(remaining) / perMinute
        let eta: String
        if mins < 1 {
            eta = "<1 min left"
        } else if mins < 60 {
            eta = "~\(Int(mins.rounded())) min left"
        } else {
            let h = Int(mins / 60)
            let m = Int(mins.truncatingRemainder(dividingBy: 60).rounded())
            eta = "~\(h)h \(m)m left"
        }
        return "Uploading \(remaining) from this device… \(eta)"
    }

    /// A server metric, or "…" until the first stats load lands (never a fake 0).
    private func stat(_ v: Int) -> String { engine.statsLoaded ? "\(v)" : "…" }

    var body: some View {
        VStack(spacing: 14) {
            // THE RECORD. A FAILED first server load shows a retry (the local funnel
            // still renders); otherwise the whole block taps to the on-device
            // day-by-day record — network-free, the live destination.
            if engine.statsError && !engine.statsLoaded {
                metricsFunnel
                HStack {
                    Label("Couldn't load your record", systemImage: "exclamationmark.triangle")
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("Retry") { Task { await engine.refreshAnalyzedCount() } }
                        .font(.caption)
                }
            } else {
                Button { showDays = true } label: { metricsFunnel }
                    .buttonStyle(.plain)
                Text("Your work history · tap to see each day")
                    .font(.caption2).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            // The local drain — this device's upload queue with an HONEST ETA
            // from the measured rate (C4: "estimating…" until a real rate exists).
            if showsSync, engine.backfillRemaining > 0 {
                Text(engine.isPaused ? "Uploads paused · \(engine.backfillRemaining) photos queued"
                     : engine.thermalHold
                        ? "Uploads waiting · the phone is hot or in Low Power Mode · \(engine.backfillRemaining) photos queued, resumes when it cools"
                     : engine.isSyncing
                        ? Self.etaLine(remaining: engine.backfillRemaining,
                                       perMinute: engine.uploadsPerMinute)
                     : engine.foregroundBudgetReached
                        ? "\(engine.backfillRemaining) photos queued for the overnight job (power + Wi-Fi) · Sync Now pushes \(Config.foregroundBackfillBudget) more"
                        : "\(engine.backfillRemaining) photos queued · Sync Now to retry")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            // Last sync line
            if showsSync {
                HStack {
                    if engine.isSyncing {
                        ProgressView()
                            .scaleEffect(0.7)
                        Text("Syncing…")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    } else if let last = engine.lastSyncDate {
                        Text("Last sync: ")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        + Text(last, style: .relative)
                            .font(.caption2)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                        + Text(" ago")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    } else {
                        Text("Never synced")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }
            }
        }
        // The on-device day-by-day record (LibraryDaysView reads LocalStore — no
        // network). Owns its own NavigationStack + Done, so present as a sheet.
        .sheet(isPresented: $showDays) { LibraryDaysView() }
        .task {
            // Fetch on appear + keep fresh. Before, the server metrics only
            // refreshed on app-foreground / after sync — so opening Today showed
            // stale "…" with no poll. This loads them now + every 30s while open.
            while !Task.isCancelled {
                if UIApplication.shared.applicationState == .active { await engine.refreshAnalyzedCount() }
                try? await Task.sleep(nanoseconds: 60_000_000_000)   // the stats read can take 15 s server-side
            }
        }
    }
}

/// "Your garage" — a horizontal strip of the owner's vehicles, so Today opens
/// onto the actual record (tap → the vehicle's build story). Self-loading via
/// get_user_garage (fast now); renders nothing until it has vehicles.
private struct GarageStrip: View {
    let userId: String
    @State private var garage: [GarageVehicle] = []
    @State private var garageError = false   // a failed load ≠ an empty garage

    var body: some View {
        Group {
            if !garage.isEmpty {
                Section("Your garage") {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
                            ForEach(garage) { v in
                                NavigationLink {
                                    VehicleDetailView(vehicleId: v.vehicle_id, embedInNavigationStack: false)
                                } label: {
                                    VStack(alignment: .leading, spacing: 4) {
                                        CachedAsyncImage(url: NukeImage.thumb(v.image_url, width: 220)) { img in
                                            img.resizable().scaledToFill()
                                        } placeholder: {
                                            Color(.secondarySystemFill)
                                                .overlay { Image(systemName: "car.side").foregroundStyle(.secondary) }
                                        }
                                        .frame(width: 104, height: 76)
                                        .clipShape(RoundedRectangle(cornerRadius: 8))
                                        Text(v.title.isEmpty ? "VEHICLE" : v.title)
                                            .font(.caption2).lineLimit(1)
                                            .frame(width: 104, alignment: .leading)
                                            .foregroundStyle(.primary)
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
                }
            } else if garageError {
                // Failed to load — never the same dead-empty render as "no vehicles".
                Section("Your garage") {
                    HStack {
                        Label("Couldn't load", systemImage: "exclamationmark.triangle")
                            .font(.footnote).foregroundStyle(.secondary)
                        Spacer()
                        Button("Retry") { Task { await load() } }
                            .font(.footnote)
                    }
                }
            }
            // loaded-and-empty → render nothing: Today already shows the funnel,
            // a brand-new owner needs no second empty box here.
        }
        .task(id: userId) { await load() }
    }

    private func load() async {
        garageError = false
        do {
            garage = try await SupabaseService.client
                .rpc("get_user_garage", params: ["p_user_id": userId])
                .execute().value
        } catch {
            garageError = true
            NSLog("NukeCapture Today garage load failed: %@", String(describing: error))
        }
    }
}

private struct MetricCell: View {
    let label: String
    let value: String
    // Optional sub-caption — used only by the ANALYZED drill ("tap to view").
    // Default nil keeps the other three cells untouched / non-tappable.
    var caption: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
                .kerning(0.5)
            Text(value)
                .font(.title2.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(Color.primary)
                .contentTransition(.numericText())
            if let caption {
                HStack(spacing: 3) {
                    Text(caption)
                    Image(systemName: "chevron.right")
                        .font(.system(.caption2, weight: .semibold))
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 4)
    }
}

// ─── Thumbnail strip ─────────────────────────────────────────────────────────

/// Horizontal strip of local PHAsset thumbnails for recently-uploaded photos.
/// Pure PhotoKit — zero network. Identifiers that no longer resolve (user
/// deleted the photo) simply render nothing.
private struct RecentUploadsStrip: View {
    let assetIdentifiers: [String]

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(assetIdentifiers, id: \.self) { id in
                    AssetThumbnail(assetIdentifier: id)
                }
            }
        }
        .frame(height: 72)
    }
}

/// Live on-device T0 detections — each pops in as the frame is read (the demo's
/// propagation): the local thumbnail + the detected label + confidence.
private struct LiveT0Strip: View {
    let atoms: [T0Atom]

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 12) {
                ForEach(atoms) { atom in
                    VStack(spacing: 4) {
                        AssetThumbnail(assetIdentifier: atom.assetID)
                        Text(atom.label.replacingOccurrences(of: "_", with: " "))
                            .font(.caption2).lineLimit(1)
                        Text("\(Int(atom.confidence * 100))%")
                            .font(.system(.caption2, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                    .frame(width: 72)
                    .transition(.scale.combined(with: .opacity))
                }
            }
            .padding(.vertical, 2)
        }
        .frame(height: 108)
        .animation(.spring(response: 0.35, dampingFraction: 0.75), value: atoms.count)
    }
}

/// One 64×64 thumbnail, loaded async from PhotoKit.
private struct AssetThumbnail: View {
    let assetIdentifier: String
    @State private var image: UIImage?

    private static let side: CGFloat = 64

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Rectangle()
                    .fill(Color(.secondarySystemFill))
            }
        }
        .frame(width: Self.side, height: Self.side)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .task(id: assetIdentifier) {
            image = await Self.loadThumbnail(for: assetIdentifier)
        }
    }

    /// Fetch the asset by identifier and request a small square thumb.
    /// deliveryMode .highQualityFormat ⇒ the handler fires exactly once, so
    /// the checked continuation cannot double-resume (.opportunistic would
    /// fire twice: degraded then final).
    private static func loadThumbnail(for identifier: String) async -> UIImage? {
        let fetch = PHAsset.fetchAssets(withLocalIdentifiers: [identifier], options: nil)
        guard let asset = fetch.firstObject else { return nil }

        let options = PHImageRequestOptions()
        options.deliveryMode = .highQualityFormat
        options.resizeMode = .fast
        options.isNetworkAccessAllowed = false   // thumbs are local-only; never spend data here

        let scale = await MainActor.run { UIScreen.main.scale }
        let target = CGSize(width: side * scale, height: side * scale)

        return await withCheckedContinuation { continuation in
            PHImageManager.default().requestImage(
                for: asset,
                targetSize: target,
                contentMode: .aspectFill,
                options: options
            ) { image, _ in
                continuation.resume(returning: image)
            }
        }
    }
}

/// One line from `get_capture_ledger`, read once per appearance. Silent when signed out or unreachable.
struct CaptureLedgerSummaryRow: View {
    @State private var line: String?
    @State private var failed = false
    var body: some View {
        Text(line ?? (failed ? "The ledger could not be read just now." : "Reading the ledger…"))
            .font(.footnote).foregroundStyle(.secondary)
            .task {
                let read = await CaptureLedgerReporter.shared.summaryLine(days: 30)
                line = read
                failed = read == nil
            }
    }
}

/// What the Capture screen's Tools offer and say, by whether this account's library may be sent (PhotoSharing).
enum CaptureTools {
    enum Control: Hashable { case syncNow, analyzeToday, repairDates, uploads, filterDecisions, syncState, accessBanner }

    /// Sync Now, Analyze Today and the Uploads switch run only behind `allowsLibrary()`, and Repair photo dates only
    /// works on photos the server already holds: for an account whose library stays on the phone (or that the server
    /// has not answered for yet, which reads the same) none of them does anything. "Photo filter decisions" is sync's
    /// own log on this phone and the last-sync / queued line is sync's state: both stay empty ("Never synced") when
    /// sync never runs. What is kept for such an account has something to say about the photos it picks: On the record
    /// (get_capture_ledger over its vehicle_images), the UPLOADED and DAYS counts (get_user_capture_stats), photo
    /// deliveries and Live analysis (its own user_image_deep_reads). The "Photos access is off" banner is for sync too:
    /// such an account picks through the system picker and needs no access, so the banner would report a fault that
    /// isn't one.
    static func controls(_ sharing: PhotoSharing.State) -> Set<Control> {
        sharing == .library ? [.syncNow, .analyzeToday, .repairDates, .uploads, .filterDecisions, .syncState, .accessBanner] : []
    }

    /// The line under the Tools. `notSent` is SyncEngine.totalSkippedOffShop: screenshots, photos from shared albums
    /// and other cameras, whose pixels never go but whose id, time and reason are reported to the capture ledger.
    static func footer(_ sharing: PhotoSharing.State, notSent: Int) -> String {
        guard sharing == .library else { return "Only photos you pick are sent." }
        let sends = "New photos send their date and rough place; vehicle and site photos send the photo."
        // No count until sync has set some aside: "0 not sent" before a sync would claim a check that hasn't run.
        guard notSent > 0 else { return sends }
        return sends + " \(notSent.formatted()) \(notSent == 1 ? "picture" : "pictures") not sent: screenshots, shared photos, other cameras."
    }
}
