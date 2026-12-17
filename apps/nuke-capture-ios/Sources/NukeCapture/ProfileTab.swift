// ProfileTab.swift — profiles: yours, and everyone else's in the same view.
//
// ProfileView is parameterized by user id so the owner's profile and any
// other profile render identically (the phonebook effect — the world is
// already populated). Data, all live prod via the anon/JWT client:
//
//   profiles                          → display name / handle
//   get_user_contribution_days(uuid)  → the work-day record (one row per
//                                       day·kind; grouped here into day rows)
//   get_user_day_receipt(uuid, date)  → tap a day, get the receipt
//   get_user_producer_signals(uuid)   → the header's activity line and chips
//                                       (work hours are LOGGED, not confirmed)
//
// v1 entry to other profiles = search by handle (.searchable over
// profiles.username).

import SwiftUI
import Supabase

// ─── Row models (exact column shapes, verified against prod) ─────────────────

struct ProfileRow: Decodable, Identifiable {
    let id: UUID
    let username: String?
    let full_name: String?
    let avatar_url: String?
    let bio: String?
    let location: String?
    let city: String?
    let role: String?
}

/// get_user_producer_signals → the profile's live + lifetime work read.
/// A signal is a function over the user's atomic data (a live feed), not a vanity
/// count. hours_* and work_days_* sum work_sessions of EVERY status (completed,
/// derived, auto-inferred); almost none are owner-confirmed, so the header says
/// "logged, unconfirmed", never "proven". We never surface confirmed-$ either.
struct ProducerSignals: Decodable {
    let last_worked: String?
    let worked_today: Bool?
    let work_days_total: Int?
    let work_days_year: Int?
    let hours_total: Int?
    let hours_year: Int?
    let current_streak: Int?
    let longest_streak: Int?
    let images_total: Int?
    let images_analyzed: Int?
    let images_today: Int?
    let active_today: Bool?
}

/// One get_user_contribution_days row: (day, kind, n).
struct ContributionRow: Decodable {
    let day: String          // "yyyy-MM-dd"
    let kind: String         // photo | event | work
    let n: Int
}

/// One get_user_contribution_calendar element — already pivoted per day. The
/// calendar RPC returns a single jsonb array (one object per day), which is
/// NOT subject to PostgREST's db-max-rows 1000-row cap that truncates the
/// (day,kind) SETOF for heavy users. This is the full-history path.
struct CalendarDay: Decodable {
    let day: String          // "yyyy-MM-dd"
    let photos: Int
    let events: Int
    let work: Int            // work sessions logged that day, any status (not owner-confirmed)
    let work_minutes: Int    // logged labor minutes, any status — unconfirmed
    /// Job dollars on confirmed work. Null for everyone but the record's own user since
    /// #1048 (money_masked true), so a non-owner's calendar must decode, not throw.
    let work_cost: Int?
    let money_masked: Bool?
}

/// Day rows after grouping (one per calendar day, newest first). Carries the
/// day-VALUE signals (labor minutes + job cost) so the timeline heats by real
/// work, not photo count — a selfie day and a welding day must not read alike.
struct DayRecord: Identifiable {
    let day: String
    var photos = 0
    var events = 0
    var work = 0
    var workMinutes = 0
    var workCost = 0
    var id: String { day }
}

/// get_user_sync_status(p_user_id) → jsonb scalar (PostgREST array-wraps it,
/// so we decode [SyncStatus] and take .first — same pattern as DayReceipt).
/// Owner-only: proves this phone's link to the record. Every field optional
/// where the contract is nullable; counts default to 0 so a partial row still
/// renders. PROVENANCE: these are server-side totals (the record's truth),
/// reconciled against SyncEngine's device-side totals in the SYNC section.
struct SyncStatus: Decodable {
    let is_owner_view: Bool?
    let synced_total: Int
    let analyzed_total: Int
    let pending_total: Int
    let filed_total: Int
    let all_sources_total: Int
    let last_synced_at: String?
    let last_taken_at: String?
}

/// get_user_day_receipt(p_user_id, p_date) → jsonb.
struct DayReceipt: Decodable {
    struct Photo: Decodable, Identifiable {
        let id: UUID
        let thumb: String?
        let url: String?
        let taken_at: String?
        // Analysis atoms — all optional. Present once the image is *understood*
        // (byok/T0 vision verdict in vehicle_observations); absent until then.
        // The evidence rail renders only what exists — never an empty shell.
        let vehicle_id: UUID?
        let file_name: String?
        let narrative: String?          // one line: what the frame shows
        let components: [String]?       // detected parts (labels)
        let part_numbers: [String]?     // verbatim text / part numbers read
        let intent: String?             // labor | inspection | parts_sourcing | … (agent's read)
        let intent_confidence: Double?
        let intent_confirmed: Bool?     // owner-confirmed? (the $410 guard)
        let owner_note: String?         // owner's OWN words about this frame (primary testimony)
        let analyzed_by: String?        // provenance: model/tier
        let analyzed_at: String?
    }
    struct WorkSession: Decodable, Identifiable {
        let id: UUID
        let vehicle_id: UUID?
        let title: String?
        let duration_minutes: Int?
        let total_job_cost: Double?
    }
    struct Receipt: Decodable, Identifiable {
        let id: UUID
        let vehicle_id: UUID?
        let vendor: String?
        let total: Double?
    }
    let date: String
    let photos: [Photo]
    let work_sessions: [WorkSession]
    let receipts: [Receipt]
    /// The database's verdict on who is reading (auth.uid() against the record's user).
    let is_owner_view: Bool?
}

// ─── Tab root: own profile (or the sample) + handle search ──────────────────

struct ProfileTab: View {
    /// Signed-in user id, or nil (explore mode: handle search and the Sign In door, no profile of anyone's
    /// standing in as a sample). A visitor sees the public view of whichever profile they open.
    let ownUserId: String?
    /// Explore mode: the door back to sign-in (toolbar). nil when signed in.
    var onSignIn: (() -> Void)? = nil
    @State private var query = ""
    @State private var results: [ProfileRow] = []
    @State private var searchError = false   // a failed handle search ≠ "no such user"
    @State private var searchFailureText: String?
    @State private var searching = false
    @State private var searchRequests = ReadRequestGuard()
    @State private var showAccount = false

    /// The profile the tab opens on: your own, or none when signed out. Never someone else's account as a sample.
    static func rootUserId(signedInAs ownUserId: String?) -> String? {
        guard let id = ownUserId?.trimmingCharacters(in: .whitespaces), !id.isEmpty else { return nil }
        return id
    }

    var body: some View {
        NavigationStack {
            Group {
                if query.trimmingCharacters(in: .whitespaces).isEmpty {
                    if let root = Self.rootUserId(signedInAs: ownUserId) {
                        ProfileView(userId: root, isOwn: true, onSignIn: onSignIn)
                    } else {
                        // Signed out: no stand-in profile. Search opens anyone's public view.
                        ContentUnavailableView {
                            Label("Find a profile", systemImage: "person.crop.circle")
                        } description: {
                            Text("Search a handle to open the public view of that profile. Sign in to see your own.")
                        } actions: {
                            if let onSignIn {
                                Button("Sign in", action: onSignIn)
                                    .buttonStyle(.borderedProminent)
                            }
                        }
                    }
                } else if searching {
                    ProgressView("Searching profiles…")
                } else if searchError && results.isEmpty {
                    // The search request failed — never read as "no such handle".
                    ContentUnavailableView {
                        Label("Couldn't search", systemImage: "exclamationmark.triangle")
                    } description: {
                        Text(searchFailureText ?? "The search failed.")
                    } actions: {
                        Button("Retry") {
                            Task { await search(query.trimmingCharacters(in: .whitespaces)) }
                        }
                        .buttonStyle(.borderedProminent)
                    }
                } else if results.isEmpty {
                    ContentUnavailableView("No profiles found", systemImage: "person.crop.circle.badge.questionmark",
                                           description: Text("Try another handle."))
                } else {
                    List(results) { row in
                        NavigationLink {
                            ProfileView(userId: row.id.uuidString.lowercased(), isOwn: false, onSignIn: onSignIn)
                        } label: {
                            VStack(alignment: .leading) {
                                Text(row.username ?? row.id.uuidString.prefix(8).lowercased())
                                if let name = row.full_name {
                                    Text(name)
                                        .font(.footnote)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Profile")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if let onSignIn {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Sign In", action: onSignIn)
                    }
                } else if ownUserId != nil {
                    // Own profile → the account sheet (sign out, deletion,
                    // site naming, photo grant state).
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            showAccount = true
                        } label: {
                            Image(systemName: "person.circle")
                        }
                        .accessibilityLabel("Account")
                    }
                }
            }
            .sheet(isPresented: $showAccount) {
                AccountView()
            }
            .searchable(text: $query, prompt: "Handle")
            .task(id: query) {
                let term = query.trimmingCharacters(in: .whitespaces)
                let request = beginSearch(term)
                guard !term.isEmpty else { return }
                try? await Task.sleep(nanoseconds: 300_000_000)   // debounce
                guard !Task.isCancelled, searchRequests.isCurrent(request) else { return }
                await search(term, request: request)
            }
        }
    }

    private func beginSearch(_ term: String) -> UUID {
        let request = searchRequests.begin()
        results = []
        searchError = false
        searchFailureText = nil
        searching = !term.isEmpty
        return request
    }

    private func search(_ term: String, request: UUID? = nil) async {
        guard !term.isEmpty, query.trimmingCharacters(in: .whitespaces) == term else { return }
        let request = request ?? beginSearch(term)
        defer { if searchRequests.isCurrent(request) { searching = false } }
        do {
            let rows: [ProfileRow] = try await SupabaseService.client
                .from("profiles")
                .select("id,username,full_name")
                .ilike("username", pattern: "%\(term)%")
                .limit(25)
                .execute()
                .value
            guard !Task.isCancelled, searchRequests.isCurrent(request), query.trimmingCharacters(in: .whitespaces) == term else { return }
            results = rows
        } catch {
            guard !Task.isCancelled, searchRequests.isCurrent(request), query.trimmingCharacters(in: .whitespaces) == term else { return }
            searchError = true
            searchFailureText = ReadFailure.text(error)
            NSLog("NukeCapture profile search failed: %@", String(describing: error))
        }
    }
}

// ─── The profile: name/handle · connections (own) · the day record ──────────

struct ProfileView: View {
    let userId: String
    var isOwn: Bool = false

    @State private var profile: ProfileRow?
    @State private var profileSettled = false     // true once load() has succeeded OR failed
    @State private var days: [DayRecord] = []
    @State private var receiptDay: UserUnderstanding.Day?
    @State private var loadError: String?
    // The garage — the user's real vehicles (get_user_garage). The app had no
    // way in to a vehicle before this; each card opens VehicleDetailView.
    @State private var garage: [GarageVehicle] = []
    @State private var unresolvedGarageSources: [GarageUnresolvedSource] = []
    @State private var garageLoaded = false      // gate the empty state so it never flashes
    @State private var garageError = false        // a FAILED load must never read as "no vehicles"
    /// The user readers (get_user_garage, get_user_understanding, get_user_producer_signals,
    /// the calendar) are EXECUTE authenticated only: a stranger, or a session whose token
    /// lapsed, gets 42501 from each. That is one permission state, said once, never three
    /// "connection dropped" cards (2026-10-13, the Profile tab as anon).
    @State private var signInNeeded = false
    var onSignIn: (() -> Void)? = nil
    private static func isPermissionDenied(_ error: Error) -> Bool {
        // 42501: EXECUTE denied. PGRST301/PGRST303: PostgREST rejected the JWT (expired, bad) before any grant.
        guard let code = (error as? PostgrestError)?.code else { return false }
        return ["42501", "PGRST301", "PGRST303"].contains(code)
    }
    // Offline fallback (LocalStore garage_vehicle mirror, write-through cache of
    // get_user_garage). When the live call fails, we render the last-cached rows
    // instead of the error card — but the UI must say so, never pretend it's live.
    @State private var garageIsCached = false
    @State private var garageCachedAt: Date?
    @State private var openVehicle: GarageVehicle?
    @State private var photoEvidence: LocalProfileEvidence?
    @State private var photoEvidenceError: String?
    @State private var showPhotoRecord = false
    @State private var showGarage = false
    @Environment(\.openGarageTab) private var openGarageTab
    @ObservedObject private var libraryIngest = LibraryIngest.shared

    // Each fact once: your own profile carries one line of relationship counts that opens the Garage
    // tab (the list lives there); a visitor sees the public owned vehicles. Intake placeholders
    // (e.g. "UNRESOLVED / Intake Quarantine") are holding areas, not vehicles: kept out of the counts
    // and shown under the photo record (PhotoPresentation.isPlaceholderVehicle).
    private var realGarage: [GarageVehicle] { garage.filter { !$0.isPlaceholder } }
    private var heldGarage: [GarageVehicle] { garage.filter(\.isPlaceholder) }
    private var currentGarage: [GarageVehicle] {
        let owned = realGarage.filter { $0.relationship == "owner" }
        // A visitor's fleet: title-backed owned only, from profile_vehicle_relationships_read_v1, which
        // shows owner to a visitor only when a title backs it (visitors cannot read title rows directly).
        guard !isOwn, let ids = visitorTitleOwnedIds else { return owned }
        return owned.filter { ids.contains($0.vehicle_id.lowercased()) }
    }

    // Owner-only: the phone↔record link, made visible. `sync` is the record's
    // server-side truth (the RPC); `engine` is this device's local truth.
    // Showing both side by side kills the "is it even linked?" doubt — they
    // reconcile in plain sight.
    @State private var sync: SyncStatus?
    @State private var syncFailureText: String?
    @State private var syncError = false          // failed link-ledger load ≠ a fresh account
    @ObservedObject private var engine = SyncEngine.shared
    @Environment(\.scenePhase) private var scenePhase

    // Recent meaningful work — the few latest UNDERSTOOD days, each a STORY (not a
    // bare photo count). Replaces the old exhaustive 1,740-row day ledger: the
    // barcode above is already the full-history navigator; this surfaces real work.
    // Source: get_user_understanding.latest (same read as Today's "Latest understood").
    @State private var latest: [UserUnderstanding.Day] = []
    @State private var latestError = false
    // Producer signals — the proof-of-work read that replaces vanity counts.
    @State private var producer: ProducerSignals?
    @State private var affiliations: [OrgAffiliationsSection.Row] = []
    @State private var affiliationsFailure: String?
    /// What the account's AI agents used and made (my_agent_usage), own profile only. Nil until it answers, and where
    /// the server has no such reader: either way nothing shows, never an empty or zero section.
    @State private var agents: JobLoad<MyAgents>?
    // The hero's model, rebuilt whenever the calendar lands (PhotoHistory over `days`).
    @State private var photoHistory: PhotoHistory?
    // Owner only: the newest frames on the record (get_user_profile_photos).
    @State private var recentPhotos: [ProfilePhoto] = []
    @State private var liveListings: [LiveListing] = []
    /// Visitor only: vehicle ids the relationship reader classes as owner (title-backed). Nil until read.
    @State private var visitorTitleOwnedIds: Set<String>?
    @State private var openLiveVehicleId: String?

    var body: some View {
        List {
            // THE PHOTO RECORD — the headline (owner, 2026-11-12: "Good to see the 82k images. Bad
            // everything else"). The count on the record, how long it has been kept, photos per month
            // across every year and the newest frames. No placeholder face, no "Your profile" title, no
            // stats strip or summary line repeating the same record. A tap goes deeper: year → day → receipt.
            Section {
                Button { showPhotoRecord = true } label: {
                    ProfilePhotoRecordHero(
                        history: photoHistory, settled: profileSettled,
                        fallbackTotal: producer?.images_total,
                        libraryCount: isOwn ? photoEvidence?.catalog.photos?.count : nil,
                        name: displayName, handle: profile?.username.flatMap { $0.isEmpty ? nil : $0 },
                        recent: recentPhotos,
                        avatarURL: NukeImage.thumb(profile?.avatar_url, width: 120),
                        bio: profile?.bio)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Opens the photo record by year")
            }
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))

            if isOwn {
                // No visible arrow: the rows stay tappable (NavigationLink), the disclosure chevron is hidden.
                NavigationLink {
                    SavedVehiclesView(accountID: userId)
                } label: {
                    Label("Saved vehicles", systemImage: "bookmark")
                }
                .navigationLinkIndicatorVisibility(.hidden)
                NavigationLink {
                    ResearchActivityView(accountID: userId)
                } label: {
                    Label("Research activity", systemImage: "chart.bar.xaxis")
                }
                .navigationLinkIndicatorVisibility(.hidden)
                .accessibilityIdentifier("profile.research")
            }

            // LIVE NOW — the owner's own live auction, joined from listing_exports to the
            // public live row. A visitor does not get this: listing_exports is own-account only,
            // and the garage vehicle may not carry the live event until the rows are merged.
            if isOwn, !liveListings.isEmpty { liveNowSection }

            // POST-AUCTION SLOT — one hook for a future post-auction component (Skylar is deciding
            // those states separately; nothing renders here yet). Keeping an ended lot out of Live now
            // is handled by the live-listing reader (#4647), not here.
            postAuctionSlot

            // The user readers refused this viewer: one card with the door, in place of the
            // garage, calendar and latest-work sections it would have filled.
            if signInNeeded {
                Section {
                    VStack(alignment: .leading, spacing: NukeSpace.md) {
                        Label(isOwn ? "Sign in to see your garage and recent work" : "Sign in to see recent work", systemImage: "person.crop.circle.badge.questionmark")
                            .font(.nukeCardTitle)
                            .foregroundStyle(Color.primary)
                        Text("Cars that are public are still shown below.")
                            .font(.nukeDetail)
                            .foregroundStyle(.secondary)
                        if let onSignIn {
                            Button("Sign in") { onSignIn() }
                                .buttonStyle(NukePrimaryButtonStyle())
                        }
                    }
                    .padding(.vertical, NukeSpace.sm)
                }
            }

            // AGENTS — connect one, see what each used and made.
            if isOwn {
                switch agents {
                case .loaded(let read): AgentsSection(read: read, garage: garage, reload: loadAgents)
                case .refused(let refusal):
                    Section("Agents") { AgentReadFailed(refusal: refusal, retry: loadAgents) }
                case .loading, nil: EmptyView()
                }
            }

            // BUILDER HISTORY — vehicles by first evidence, work (inferred apart from confirmed) and, for
            // the account itself, money. One row each from the versioned read functions; each drills into
            // the reader's own breakdown. The vehicle row opens the Garage tab, which owns the list.
            BuilderHistorySection(userId: userId, isOwn: isOwn, openGarage: openGarageAction)

            // A visitor: the public vehicles the person owns (the Garage tab is the owner's own list).
            if !isOwn {
                if !garage.isEmpty { garageSection } else if garageError { garageErrorSection }
            } else if garageLoaded && garage.isEmpty && unresolvedGarageSources.isEmpty && !garageError {
                // Cold start: say how cars arrive, never a dead profile.
                emptyGarageSection
            }

            ProviderFaceSection(userId: userId, isOwn: isOwn)

            // ORGANIZATIONS — the person's memberships with each relation's weight (user_org_relations), on their
            // own profile only: the owner took organizations off the profile face on 2026-06-13 ("I don't want those
            // showing up"; UserWorkspaceContent.tsx), and the web shows them only on the signed-in capsule.
            if isOwn { OrgAffiliationsSection(rows: affiliations, failureText: affiliationsFailure) }

            if isOwn { ObservedCarsSection(userId: userId) }

            if let loadError {
                Section {
                    HStack {
                        Text(loadError)
                            .font(.footnote)
                            .foregroundStyle(.red)
                        Spacer()
                        Button("Retry") { Task { await load() } }
                            .font(.footnote)
                    }
                }
            }

            // LATEST WORK — the most recent UNDERSTOOD days as STORIES, capped. Each row → its day receipt.
            if !latest.isEmpty {
                Section("Latest work") {
                    ForEach(latest.prefix(6)) { day in
                        Button { receiptDay = day } label: {
                            latestRow(day)
                        }
                    }
                }
            } else if latestError {
                Section("Latest work") {
                    HStack {
                        Label("Couldn't load", systemImage: "exclamationmark.triangle")
                            .font(.footnote).foregroundStyle(.secondary)
                        Spacer()
                        Button("Retry") { Task { await loadLatest() } }
                            .font(.footnote)
                    }
                }
            }
        }
        .sheet(item: $receiptDay) { day in
            DayReceiptView(userId: userId, date: day.date, selectedVehicleID: day.vehicle_id)
                .presentationDetents([.medium, .large])
        }
        .navigationDestination(isPresented: $showPhotoRecord) {
            // The drill: by year → day → receipt. The pipeline's own counts (uploads, filing, on-device
            // reads, album sync) and the sync ledger live here, one level down, for the account itself.
            ProfilePhotoHistoryView(
                userId: userId, history: photoHistory, days: days, isOwn: isOwn,
                record: isOwn ? AnyView(ProfilePhotoRecordView(
                    userId: userId, sync: sync, evidence: photoEvidence, vehicles: garage, held: heldGarage,
                    evidenceError: photoEvidenceError, albumSyncSummary: libraryIngest.albumSyncSummary)) : nil
            ) {
                if isOwn { syncSection }
            }
        }
        .navigationDestination(isPresented: $showGarage) { GarageView(userId: userId) }
        // (openVehicle sheet moved onto garageSection — avoids two .sheet on one view)
        .onReceive(NotificationCenter.default.publisher(for: SubjectResolutionEngine.didChange)) { _ in
            Task { await loadGarage() }
        }
        // One appear pass: the reads run concurrently; photo evidence loads once, after the catalog refresh.
        .task(id: userId) { await loadOnAppear() }
        // The ingestion card's server half: refresh while visible and active, paused in the background.
        .task(id: "\(userId)|\(scenePhase == .active)") {
            guard isOwn, scenePhase == .active else { return }
            while !Task.isCancelled {
                let wait = IngestionRefresh.next(for: ingestionState)
                do { try await Task.sleep(for: .seconds(wait)) } catch { return }
                await loadSync()
            }
        }
        // Another account signed in: the last one's agents never show under it.
        .onChange(of: userId) { agents = nil }
        // Back from an assistant's own page: an agent connected there shows as connected here.
        .onChange(of: scenePhase) { _, phase in
            if phase == .active, agents != nil { Task { await loadAgents() } }
        }
        .onChange(of: engine.isSyncing) { _, syncing in
            if !syncing && isOwn && scenePhase == .active { Task { await loadSync() } }
        }
        .onChange(of: libraryIngest.running) { _, running in
            if !running && isOwn { Task { await loadPhotoEvidence() } }
        }
    }

    private func loadOnAppear() async {
        async let profileRead: Void = load()
        async let syncRead: Void = loadSync()   // owner-only inside loadSync
        async let garageRead: Void = loadGarage()
        async let latestRead: Void = loadLatest()
        async let producerRead: Void = loadProducer()
        async let affiliationsRead: Void = loadAffiliations()
        async let agentsRead: Void = loadAgents()
        async let photoRead: Void = runPhotoPipeline()
        async let recentRead: Void = loadRecentPhotos()
        async let liveRead: Void = loadLiveListings()
        _ = await (profileRead, syncRead, garageRead, latestRead, producerRead, affiliationsRead, agentsRead, photoRead, recentRead, liveRead)
    }

    /// Own profile: the vehicle row opens the Garage tab (or pushes the Garage screen off-tab). Nil for a visitor.
    private var openGarageAction: (() -> Void)? {
        guard isOwn else { return nil }
        let openTab = openGarageTab
        let show = $showGarage
        return { if let openTab { openTab() } else { show.wrappedValue = true } }
    }

    private func loadRecentPhotos() async {
        guard isOwn else { return }
        do { recentPhotos = try await RecentPhotoReader.load(userId: userId) }
        catch { NSLog("NukeCapture recent photos failed: %@", String(describing: error)) }
    }

    private func loadAffiliations() async {
        guard isOwn else { return }
        do { affiliations = try await OrgAffiliationsSection.load(userId: userId); affiliationsFailure = nil }
        catch { if affiliations.isEmpty { affiliationsFailure = ReadFailure.text(error) } }
    }

    /// The reader answers for the signed-in account, so it is asked only when this is that account's profile. An answer on
    /// screen outlives a refresh that fails: after an hour away the first request can go out before the session is renewed,
    /// and that must not turn a loaded profile into its sign-in state.
    private func loadAgents() async {
        guard isOwn, SupabaseService.currentUserId?.lowercased() == userId.lowercased() else { agents = nil; return }
        let answer = await MyAgentReaders.usage(days: 30)
        guard !Task.isCancelled, SupabaseService.currentUserId?.lowercased() == userId.lowercased() else { return }
        guard case .refused(let refusal) = answer else { agents = answer; return }
        if case .loaded = agents { return }
        switch refusal.kind {
        case .readerPending: agents = nil
        case .signInNeeded, .notPermitted, .signInRefused: agents = nil; signInNeeded = true
        case .failed, .unavailable: agents = answer
        }
    }

    /// Catalog refresh → ONE evidence load → optional on-device review → native album sync.
    /// Review completion reloads evidence through `onChange(libraryIngest.running)`; the album
    /// sync reloads only when it reports a change.
    private func runPhotoPipeline() async {
        guard isOwn else { return }
        await LibraryStore.shared.ensureAlbumCatalog()
        guard !Task.isCancelled else { return }
        await loadPhotoEvidence()
        // OCR over originals: on a charger at a nominal temperature only (LibraryIngest).
        if LibraryIngest.mayReviewInForeground {
            await libraryIngest.runAlbumReview(budget: 24)
        }
        let before = libraryIngest.albumSyncSummary
        await libraryIngest.syncNativeAlbums()
        if libraryIngest.albumSyncSummary != before { await loadPhotoEvidence() }
    }

    private var ingestionSnapshot: IngestionSnapshot {
        var s = IngestionSnapshot()
        s.isPaused = engine.isPaused; s.thermalHold = engine.thermalHold; s.authProblem = engine.authProblem
        s.isSyncing = engine.isSyncing; s.uploadsPending = engine.backfillRemaining; s.uploadsThisPass = engine.totalSynced
        s.scanning = libraryIngest.running || engine.isReconciling
        s.scanned = libraryIngest.scanned; s.scanTarget = libraryIngest.target
        s.lastDeviceSync = engine.lastSyncDate
        if let e = photoEvidence { s.matched = e.matched; s.suggested = e.conflicted; s.unresolved = e.unresolved }
        if let sync {
            s.serverSynced = sync.synced_total; s.serverAnalyzed = sync.analyzed_total
            s.serverPending = sync.pending_total; s.serverFiled = sync.filed_total
            s.lastServerSync = IngestionRefresh.parse(sync.last_synced_at)
        }
        s.serverError = syncError
        return s
    }
    private var ingestionState: IngestionState { IngestionState.derive(ingestionSnapshot) }

    @ViewBuilder private var ingestionCard: some View {
        let snap = ingestionSnapshot
        let state = IngestionState.derive(snap)
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                if state.isActive { ProgressView().controlSize(.small) }
                else { Image(systemName: state.systemImage).foregroundStyle(.secondary) }
                Text(state.title).font(.subheadline.weight(.medium)).monospacedDigit()
            }
            let details = [
                snap.matched > 0 ? "\(snap.matched.formatted()) matched" : nil,
                snap.suggested > 0 ? "\(snap.suggested.formatted()) suggested" : nil,
                snap.unresolved > 0 ? "\(snap.unresolved.formatted()) unmatched" : nil,
                snap.uploadsPending > 0 && state != .uploading(snap.uploadsPending) ? "\(snap.uploadsPending.formatted()) waiting to upload" : nil
            ].compactMap { $0 }
            if !details.isEmpty {
                Text(details.joined(separator: " · ")).font(.caption).monospacedDigit().foregroundStyle(.secondary)
            }
            if let last = snap.lastSync {
                Text("Last sync \(RelativeDateTimeFormatter().localizedString(for: last, relativeTo: Date()))")
                    .font(.caption2).foregroundStyle(.tertiary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func loadPhotoEvidence() async {
        do {
            let method = LibraryIngest.albumMethodVersion
            photoEvidence = try await Task.detached {
                try LocalStore.shared.profileEvidence(userId: userId, methodVersion: method)
            }.value
            photoEvidenceError = nil
        } catch { photoEvidenceError = "Photo evidence unavailable" }
    }

    // ─── Latest work — recent understood days as stories (get_user_understanding) ─
    /// One story row: the detective's read of the day leads; a day not yet narrated
    /// falls back to its vehicle + classification. Footer = vehicle · frames · date.
    /// Mirrors Today's "Latest understood" row (develop from what exists).
    @ViewBuilder private func latestRow(_ d: UserUnderstanding.Day) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if let story = d.story, !story.isEmpty {
                Text(story)
                    .font(.footnote)
                    .foregroundStyle(Color.primary)
                    .lineLimit(3)
            } else {
                // Titled by the vehicle (year make model), never the generic classification
                // "work session". The vehicle is named once: the footer does not repeat it.
                Text(latestVehicleTitle(d))
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Color.primary)
                    .lineLimit(1)
                if let title = LatestWorkCopy.classification(d.title) {
                    Text(title)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            HStack(spacing: 6) {
                if let story = d.story, !story.isEmpty {
                    Text(latestVehicleTitle(d)).lineLimit(1)
                    Text("·")
                }
                if let frames = d.frames, frames > 0 {
                    Text(NukeDisplay.count(frames, "frame"))
                    Text("·")
                }
                Text(d.date)
                Spacer(minLength: 0)
            }
            .font(.caption2).monospacedDigit()
            .foregroundStyle(.tertiary)
        }
        .padding(.vertical, 3)
    }

    /// Year make model for a Latest work row; the year from the profile's garage read when present.
    private func latestVehicleTitle(_ d: UserUnderstanding.Day) -> String {
        let id = d.vehicle_id?.uuidString.lowercased()
        let year = id.flatMap { vid in garage.first { $0.vehicle_id.lowercased() == vid }?.year }
        return LatestWorkCopy.vehicleTitle(year: year, make: d.make, model: d.model, fallback: d.vehicleTitle)
    }

    /// get_user_understanding RETURNS a bare jsonb OBJECT (not array-wrapped) —
    /// decode it directly (same as Today's fetch). `.latest` is already a curated
    /// recent set; we cap at 6 in the view.
    private func loadLatest() async {
        latestError = false
        do {
            let u: UserUnderstanding = try await SupabaseService.client
                .rpc("get_user_understanding", params: ["p_user_id": userId])
                .execute()
                .value
            latest = u.latest
        } catch {
            if Self.isPermissionDenied(error) { signInNeeded = true; return }
            latestError = true
            NSLog("NukeCapture profile latest work failed: %@", String(describing: error))
        }
    }

    /// The proof-of-work signals for the header (get_user_producer_signals, one call).
    private func loadProducer() async {
        do {
            producer = try await SupabaseService.client
                .rpc("get_user_producer_signals", params: ["p_user_id": userId])
                .execute()
                .value
        } catch {
            if Self.isPermissionDenied(error) { signInNeeded = true; return }
            NSLog("NukeCapture producer signals failed: %@", String(describing: error))
        }
    }

    /// The profile's name, or — for your own profile when the server's name is blank or an
    /// auto-generated stand-in — the full name Apple gave at first sign-in, kept on this phone.
    private var displayName: String? {
        ProfileDisplayName.resolve(
            profileName: profile?.full_name,
            email: isOwn ? SupabaseService.currentUserEmail : nil,
            savedName: isOwn ? ProfileDisplayName().saved(for: userId) : nil)
    }

    // ─── Live now (owner) ───────────────────────────────────────────────────
    /// The single slot for a future post-auction component. Empty today.
    @ViewBuilder private var postAuctionSlot: some View {
        EmptyView()
    }

    @ViewBuilder private var liveNowSection: some View {
        Section {
            ForEach(liveListings) { listing in
                Button { openLiveVehicleId = listing.garageVehicleId } label: {
                    NukeLiveStrip(listing: listing, title: liveTitle(listing), showsBuyers: true)
                        .padding(.horizontal, NukeSpace.md + 2).padding(.vertical, NukeSpace.md)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                        // Liquid Glass (owner, 2026-12-09): native .glassEffect through nukeSurface.
                        .environment(\.nukeSurfaceStyle, .glass)
                        .nukeSurface()
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
                .accessibilityLabel(Text(NukeLiveStrip.spoken(listing, title: liveTitle(listing), now: Date())))
                .accessibilityHint(Text("Opens the vehicle profile"))
                .accessibilityIdentifier("liveListing.\(listing.garageVehicleId)")
                    .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }
        }
        .sheet(isPresented: Binding(
            get: { openLiveVehicleId != nil },
            set: { if !$0 { openLiveVehicleId = nil } }
        )) {
            if let id = openLiveVehicleId {
                VehicleDetailView(vehicleId: id, embedInNavigationStack: true)
            }
        }
    }

    private func liveTitle(_ listing: LiveListing) -> String? {
        let title = garage.first { $0.vehicle_id.lowercased() == listing.garageVehicleId.lowercased() }?.title
        return title?.isEmpty == false ? title : nil
    }

    private func loadLiveListings() async {
        guard isOwn else { return }
        if case .loaded(let rows) = await LiveListingReader.load(account: userId) {
            liveListings = rows
        }
    }

    // ─── Garage (a visitor's view) ───────────────────────────────────────────
    /// A visitor's view: the public vehicles the person owns (loadPublicGarage).
    @ViewBuilder private var garageSection: some View {
        if !currentGarage.isEmpty {
            Section {
                ForEach(currentGarage) { v in garageRow(v) }
            } header: {
                Text("The fleet · \(currentGarage.count)")
            }
            // Vehicle sheet lives HERE (on the garage section), NOT stacked as a second
            // .sheet on the same List as the day-receipt sheet — two .sheet(item:) on one
            // view is the SwiftUI pitfall where the second silently fails to present.
            .sheet(item: $openVehicle) { v in
                VehicleDetailView(vehicleId: v.vehicle_id, embedInNavigationStack: true)
            }
        }
    }

    @ViewBuilder private func garageRow(_ v: GarageVehicle) -> some View {
        Button { openVehicle = v } label: {
            // No estimate on a garage row: get_user_garage's current_value is the class-stratified
            // model estimate that the vehicle page hides unless the market defends it (#1065, the
            // web's marketDefends), and the garage reader carries no such verdict. It returns when
            // the reader does (review round two, 2026-10-13).
            NukeVehicleCard(size: .row, photoURL: NukeImage.thumb(v.image_url, width: 300), maxPixel: 480,
                            name: v.title, year: v.year, make: v.make, model: v.model,
                            detail: v.image_count > 0 ? NukeDisplay.count(v.image_count, "photo") : "No photos yet",
                            vehicleId: v.vehicle_id, showsChevron: false) {
                if v.relationship != "owner" {
                    Text(v.relationshipLabel).font(.footnote).foregroundStyle(.secondary)
                }
                if let detail = v.relationshipDetail {
                    Text(detail).font(.caption).foregroundStyle(.secondary)
                }
                if let period = v.relationshipPeriod {
                    Text(period).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    /// A stranger's view of a garage, as the web's VehicleCollection reads it for a public profile:
    /// the vehicles the person holds by an active owner or co_owner permission or an approved
    /// title, public only, not deleted, newest first, 50 at most. Never get_user_garage, which is
    /// the owner's own reader: SECURITY DEFINER with no viewer check, it answers any signed-in
    /// account with private and deleted vehicles and purchase prices (review round two,
    /// 2026-10-13; migration 20260709180000 called its anon revoke "NOT the root fix").
    private func loadPublicGarage() async {
        garageError = false
        defer { garageLoaded = true }
        struct IdRow: Decodable { let vehicle_id: String }
        do {
            async let permsT: [IdRow] = SupabaseService.client.from("vehicle_user_permissions").select("vehicle_id")
                .eq("user_id", value: userId).is("revoked_at", value: nil).in("role", values: ["owner", "co_owner"]).execute().value
            // Title-backed owned, from the SECURITY DEFINER relationship reader: a visitor cannot read
            // another account's ownership_verifications (RLS is own-account only).
            async let relT: VehicleRelationshipsRead? = try? await BuilderHistoryReader.vehicles(userId: userId)
            let rel = await relT
            let titleOwned = rel?.vehicles.map { vs in
                Set(vs.filter { ($0.ownership_class ?? "").lowercased() == "owner" }.map { $0.vehicle_id.lowercased() })
            }
            visitorTitleOwnedIds = titleOwned
            let ids = Array(Set((try await permsT).map { $0.vehicle_id.lowercased() } + Array(titleOwned ?? [])))
            guard !ids.isEmpty else { garage = []; garageIsCached = false; return }
            let metadata: [GarageMetadata] = try await SupabaseService.client.from("vehicles")
                .select("id,year,make,model,normalized_model,trim,vin,primary_image_url,image_count")
                .in("id", values: ids).eq("is_public", value: true).is("deleted_at", value: nil)
                .order("year", ascending: false).limit(50).execute().value
            garage = metadata.map { m in
                GarageVehicle(vehicle_id: m.id, year: m.year, make: m.make,
                              model: m.normalized_model?.isEmpty == false ? m.normalized_model : m.model,
                              trim_name: m.trim, image_url: m.primary_image_url, current_value: nil,
                              image_count: m.image_count ?? 0, relationship: "owner", vin: m.vin)
            }
            garageIsCached = false; garageCachedAt = nil
        } catch {
            NSLog("NukeCapture public garage load failed: %@", String(describing: error))
            garageError = true
        }
    }

    private func loadGarage() async {
        guard isOwn else { await loadPublicGarage(); return }
        garageError = false
        do {
            let own = try await GarageReaders.ownGarage(userId: userId)
            let rows = own.vehicles
            let unresolved = own.unresolved
            garage = rows
            unresolvedGarageSources = unresolved
            garageIsCached = false
            garageCachedAt = nil
            // Write-through: mirror the live rows into the offline cache (same
            // pattern as LocalStore's v4 cloud-verdict cache) so a later
            // network-down load can render this instead of the error card.
            LocalStore.shared.cacheGarage(userId: userId, vehicles: rows)
            if isOwn && SupabaseService.currentUserId == userId.lowercased() {
                try LocalStore.shared.cacheUnresolvedGarageSources(userId: userId, sources: unresolved)
            }
            if isOwn { await loadPhotoEvidence() }
        } catch {
            if Self.isPermissionDenied(error) { signInNeeded = true; garageError = false; return }
            NSLog("NukeCapture garage load failed: %@", String(describing: error))
            unresolvedGarageSources = isOwn && SupabaseService.currentUserId == userId.lowercased()
                ? ((try? LocalStore.shared.cachedUnresolvedGarageSources(userId: userId)) ?? []) : []
            // No network (or a real server error) — fall back to the offline
            // mirror rather than the error card, IF we have one cached. A truly
            // fresh account/device with nothing cached yet still surfaces the
            // honest "couldn't load" state, same as before this change.
            if let cached = LocalStore.shared.cachedGarage(userId: userId), !cached.vehicles.isEmpty {
                garage = GarageVehicle.applying([], to: cached.vehicles.map(\.projection))
                garageIsCached = true
                garageCachedAt = cached.cachedAt
                garageError = false
            } else if !unresolvedGarageSources.isEmpty {
                garage = []; garageIsCached = true; garageError = false
            } else {
                // Don't swallow: a failed load with nothing cached must surface as
                // "couldn't load", never fall through to the empty state.
                garageError = true
                garageIsCached = false
            }
        }
        garageLoaded = true
    }

    private struct GarageMetadata: Decodable {
        let id: String
        let year: Int?
        let make: String?
        let model: String?
        let normalized_model: String?
        let trim: String?
        let vin: String?
        let primary_image_url: String?
        let image_count: Int?
    }

    // ─── Garage failed to load — distinct from "no vehicles yet". ─────────────
    private var garageErrorSection: some View {
        Section {
            VStack(spacing: NukeSpace.md) {
                Image(systemName: "wifi.exclamationmark").font(.title).foregroundStyle(.secondary)
                Text("We couldn't load your garage").font(.nukeCardTitle)
                Text("Your cars are safe. Check your connection and try again.")
                    .font(.nukeDetail).foregroundStyle(.secondary).multilineTextAlignment(.center)
                Button("Try again") { Task { await loadGarage() } }
                    .buttonStyle(NukePrimaryButtonStyle())
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, NukeSpace.md)
        } header: {
            Text("Garage")
        }
    }

    // ─── Empty garage — the living "what's coming" state (cold-start) ─────────
    // A new user has no vehicles yet. Don't hide the section (dead profile) — say
    // plainly how cars arrive: photos at a confirmed site develop into them.
    private var emptyGarageSection: some View {
        Section {
            VStack(spacing: NukeSpace.sm) {
                Image(systemName: "car.side").font(.system(size: 36)).foregroundStyle(.tertiary)
                Text("Your garage is empty")
                    .font(.nukeCardTitle)
                    .foregroundStyle(Color.primary)
                Text("Take photos of a car at a work site and it shows up here.")
                    .font(.nukeDetail)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, NukeSpace.lg)
        } header: {
            Text("Garage")
        }
    }

    // ─── SYNC section: the link, in a traditional ledger ─────────────────────
    // Header line names the linked account; rows are the record's totals
    // (monospaced, source-labeled). The analyzed row drills into the actual
    // understood frames. A final "this device" line folds in SyncEngine's
    // local counts so phone and record reconcile on screen. Zeros are skipped
    // (PROVENANCE: never a lone "—" row for absent data).
    @ViewBuilder private var syncSection: some View {
        Section {
            ingestionCard
            // Identity confirmation — this handle IS the linked account.
            if let who = profile?.username ?? profile?.full_name {
                LabeledContent("Linked account") {
                    Text(who).foregroundStyle(.secondary)
                }
            }

            if let sync {
                // Synced, filed and analyzed are said once, on the header's photo line.
                if sync.pending_total > 0 {
                    LabeledContent("Pending") {
                        Text("\(sync.pending_total)")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                }
                if let last = sync.last_synced_at {
                    LabeledContent("Last sync") {
                        Text(relativeOrPrefix(last))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                }
            } else if syncError {
                // The ledger load failed — never let that read as a zeroed,
                // never-synced account. Say it plainly, offer a way back.
                LabeledContent("Status") {
                    Button("Retry") { Task { await loadSync() } }
                }
                Text("Couldn't load your sync history. \(syncFailureText ?? "Please try again.")")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            // This device's own truth — reconciles the phone against the
            // record. Honest present values only (skip when nothing to show).
            if SupabaseService.currentUserId != nil,
               let line = deviceLine {
                LabeledContent("This device") {
                    Text(line)
                        .font(.footnote)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }
        } header: {
            Text("Sync")
        }
    }

    /// "N uploaded · M queued" from SyncEngine — drops either half when zero,
    /// returns nil when both are zero (nothing honest to show).
    private var deviceLine: String? {
        var parts: [String] = []
        if engine.totalSynced > 0 { parts.append("\(engine.totalSynced) uploaded") }
        if engine.backfillRemaining > 0 { parts.append("\(engine.backfillRemaining) queued") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// Parse the ISO last-sync stamp to a relative string; fall back to the
    /// raw prefix(16) ("2026-06-14T03:12") if it doesn't parse.
    private func relativeOrPrefix(_ raw: String) -> String {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let date = iso.date(from: raw)
            ?? { let p = ISO8601DateFormatter(); return p.date(from: raw) }()
        if let date {
            return RelativeDateTimeFormatter().localizedString(for: date, relativeTo: Date())
        }
        return String(raw.prefix(16))
    }

    /// Owner-only: load the server-side sync ledger. get_user_sync_status
    /// RETURNS jsonb (a bare object, NOT a SETOF) — verified live 2026-06-23:
    /// the wire payload is `{"synced_total":5275,...}`, not `[{...}]`. Decode
    /// the object directly (same pattern as get_user_producer_signals /
    /// get_user_understanding). The old `[SyncStatus].first` decode threw a
    /// DecodingError on every load → the Sync section always showed its error
    /// state while real data sat on the wire.
    private func loadSync() async {
        guard isOwn else { return }
        syncError = false
        do {
            let status: SyncStatus = try await SupabaseService.client
                .rpc("get_user_sync_status", params: ["p_user_id": userId])
                .execute()
                .value
            sync = status
        } catch {
            syncError = true
            syncFailureText = ReadFailure.text(error)
            NSLog("NukeCapture sync status failed: %@", String(describing: error))
        }
    }

    private func load() async {
        do {
            let rows: [ProfileRow] = try await SupabaseService.client
                .from("profiles")
                .select("id,username,full_name,avatar_url,bio,location,city")
                .eq("id", value: userId)
                .limit(1)
                .execute()
                .value
            profile = rows.first

            // Full-history path FIRST: get_user_contribution_calendar returns a
            // single jsonb array (one row per day), bypassing the db-max-rows
            // 1000-row cap that truncated the (day,kind) SETOF — for Skylar that
            // cap dropped ~980 real work-days and started the barcode at an
            // arbitrary 2024 wall. Decode the scalar via [[CalendarDay]].first
            // (PostgREST array-wraps a scalar function result). If the RPC isn't
            // deployed yet (404), fall back to the capped (day,kind) RPC so the
            // timeline still renders a working organ (C4) — it auto-upgrades to
            // full history once the migration lands.
            // Fall back to the capped reader only when the full-history RPC is missing
            // (PostgREST 404, code PGRST202); any other failure is a failure, never a
            // silent downgrade to the 1,000-row reader (that is how a decoder change hid
            // every non-owner's history).
            do {
                let calendar = try await loadCalendar()
                days = calendar.isEmpty ? try await loadContributionDays() : calendar
            } catch let e as PostgrestError where e.code == "PGRST202" {
                days = try await loadContributionDays()
            }
            photoHistory = PhotoHistory(days: days)
            loadError = nil
        } catch {
            if Self.isPermissionDenied(error) { signInNeeded = true; loadError = nil; profileSettled = true; return }
            loadError = ReadFailure.text(error)
            NSLog("NukeCapture profile load failed: %@", String(describing: error))
        }
        profileSettled = true
    }

    /// Full-history calendar: one jsonb array, uncapped. Throws if the RPC is
    /// missing (404) so the caller can fall back to the capped SETOF.
    private func loadCalendar() async throws -> [DayRecord] {
        // get_user_contribution_calendar → jsonb scalar; PostgREST array-wraps
        // it, so decode [[CalendarDay]] and take .first (same shape pattern as
        // get_user_day_receipt). An empty profile returns [] → no throw.
        // RETURNS jsonb array → PostgREST sends it BARE (verified against prod:
        // top-level list of day objects, NOT array-wrapped). Decode [CalendarDay]
        // directly — the old [[CalendarDay]].first assumption threw and silently
        // pinned every heavy user to the 1000-row-capped fallback.
        let cal: [CalendarDay] = try await SupabaseService.client
            .rpc("get_user_contribution_calendar", params: ["p_user_id": userId])
            .execute()
            .value
        return cal
            .map { DayRecord(day: $0.day, photos: $0.photos, events: $0.events,
                             work: $0.work, workMinutes: $0.work_minutes, workCost: $0.work_cost ?? 0) }
            .sorted { $0.day > $1.day }   // newest first (matches the day list)
    }

    /// Fallback: the capped (day,kind,n) SETOF. Truncated to 1000 rows for heavy
    /// users — kept only so the timeline is a working organ before the calendar
    /// RPC is deployed.
    private func loadContributionDays() async throws -> [DayRecord] {
        let contributions: [ContributionRow] = try await SupabaseService.client
            .rpc("get_user_contribution_days", params: ["p_user_id": userId])
            .execute()
            .value
        var byDay: [String: DayRecord] = [:]
        for row in contributions {
            var rec = byDay[row.day] ?? DayRecord(day: row.day)
            switch row.kind {
            case "photo": rec.photos += row.n
            case "work":  rec.work += row.n
            default:      rec.events += row.n
            }
            byDay[row.day] = rec
        }
        return byDay.values.sorted { $0.day > $1.day }
    }
}

// ─── Day receipt: what the day actually was ──────────────────────────────────

struct DayReceiptView: View {
    let userId: String
    let date: String

    // Latest work picks a vehicle, but the day still spans every project.
    var selectedVehicleID: UUID? = nil

    @EnvironmentObject private var session: SessionStore
    @State private var accountAtOpen = SupabaseService.currentUserId
    @State private var accountChanged = false
    @State private var receipt: DayReceipt?
    @State private var loadError: String?
    @State private var loaded = false       // prevents infinite ProgressView on empty result

    private var accountMatches: Bool {
        !accountChanged && accountAtOpen == session.viewerId
            && accountAtOpen == SupabaseService.currentUserId
            && (accountAtOpen == nil || session.isSignedIn)
    }

    var body: some View {
        Group {
            if accountMatches {
                dayStack
                    .task { await load() }
            } else {
                ContentUnavailableView("Account changed", systemImage: "person.crop.circle.badge.exclamationmark",
                                       description: Text("Reopen the day from the profile."))
            }
        }
        .onChange(of: accountMatches, initial: true) { _, matches in
            if !matches {
                accountChanged = true
                receipt = nil
                loadError = nil
            }
        }
    }

    private var dayStack: some View {
        NavigationStack {
            List {
                if let receipt {
                    daySections(receipt)
                } else if let loadError, loadError.hasPrefix("Sign in") {
                    // Not a network failure: the reader is for signed-in accounts.
                    ContentUnavailableView {
                        Label(loadError, systemImage: "person.crop.circle.badge.questionmark")
                    } description: {
                        Text("Day receipts are read by signed-in accounts.")
                    }
                } else if let failure = loadError {
                    // Failed ≠ empty — offer a way back, never a dead red string.
                    ContentUnavailableView {
                        Label("Couldn't load the day", systemImage: "exclamationmark.triangle")
                    } description: {
                        Text(failure)
                    } actions: {
                        Button("Retry") { Task { loaded = false; loadError = nil; await load() } }
                            .buttonStyle(.borderedProminent)
                    }
                } else if loaded {
                    // Empty RPC result — loaded but no receipt rows
                    Text("No work logged this day.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    // Worklight: a labeled stage, never a bare spinner.
                    VStack(spacing: 8) {
                        ProgressView()
                        Text("Loading \(date)…")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle(date)
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    @ViewBuilder private func daySections(_ receipt: DayReceipt) -> some View {
        // Keep both checks: the reader masks money and private records for non-owners,
        // and a different signed-in account must never inherit an open day.
        let moneyVisible = receipt.is_owner_view == true && accountMatches && accountAtOpen == userId.lowercased()
        if !receipt.photos.isEmpty {
            Section {
                RemoteThumbGrid(photos: receipt.photos, selectedVehicleID: selectedVehicleID)
                    .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
            } header: {
                Text("\(NukeDisplay.count(receipt.photos.count, "photo")) · Capture times in UTC")
            } footer: {
                if let selectedVehicleID, receipt.photos.contains(where: { $0.vehicle_id == selectedVehicleID }) {
                    Text("Outlined photos are linked to the selected vehicle.")
                }
                if receipt.photos.count >= 60 {
                    Text("This view returns the first 60 photos. Later photos may be missing.")
                }
            }
        }
        if !receipt.work_sessions.isEmpty {
            Section {
                ForEach(receipt.work_sessions) { work in
                    let row = workRow(work, moneyVisible: moneyVisible)
                    if let vehicleID = work.vehicle_id {
                        NavigationLink {
                            VehicleDetailView(vehicleId: vehicleID.uuidString.lowercased(), embedInNavigationStack: false)
                        } label: { row }
                    } else {
                        row
                    }
                }
            } header: {
                Text("Work")
            } footer: {
                Text("Recorded durations can include estimates and may differ from booked hours.")
                if !moneyVisible { Text("Costs are shown to the record's owner.") }
            }
        }
        if moneyVisible {
            DayWorkingNotesLink(userId: userId, date: receipt.date)
        }
        if moneyVisible, !receipt.receipts.isEmpty {
            Section("Receipts") {
                ForEach(receipt.receipts) { item in
                    let row = LabeledContent(item.vendor ?? "Receipt") {
                        if let total = item.total {
                            Text(total, format: .currency(code: "USD")).monospacedDigit()
                        }
                    }
                    // ReceiptEvidenceView rechecks the exact live link before displaying evidence.
                    if let vehicleID = item.vehicle_id {
                        NavigationLink {
                            ReceiptEvidenceView(receiptId: item.id, vehicleId: vehicleID)
                        } label: { row }
                    } else {
                        row
                    }
                }
            }
        }
    }

    private func workRow(_ work: DayReceipt.WorkSession, moneyVisible: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(work.title ?? "Work session")
            if let selectedVehicleID, selectedVehicleID == work.vehicle_id {
                Label("Selected vehicle", systemImage: "car")
                    .font(.caption).foregroundStyle(.secondary)
            }
            HStack(spacing: 8) {
                if let minutes = work.duration_minutes, minutes > 0 {
                    Text("\(formatMinutes(minutes)) recorded")
                } else {
                    Text("Duration unavailable")
                }
                if moneyVisible, let cost = work.total_job_cost, cost > 0 {
                    Text(cost, format: .currency(code: "USD"))
                }
            }
            .font(.subheadline).monospacedDigit().foregroundStyle(.secondary)
        }
    }

    private func load() async {
        guard accountMatches, !Task.isCancelled else { return }
        do {
            // get_user_day_receipt RETURNS jsonb (scalar). PostgREST returns it as a
            // BARE OBJECT ({...}), not array-wrapped (proven over the wire for the
            // sibling get_user_understanding) — the old [DayReceipt].first decode
            // silently failed. Decode the raw bytes tolerantly: object first, then
            // array-wrapped, so neither shape can ever silently break the receipt.
            let raw = try await SupabaseService.client
                .rpc("get_user_day_receipt",
                     params: ["p_user_id": userId, "p_date": date])
                .execute()
                .data
            guard accountMatches, !Task.isCancelled else { return }
            let dec = JSONDecoder()
            let day: DayReceipt?
            if let one = try? dec.decode(DayReceipt.self, from: raw) {
                day = one
            } else {
                day = try dec.decode([DayReceipt].self, from: raw).first
            }
            if day?.is_owner_view == true, accountAtOpen != userId.lowercased() {
                accountChanged = true
                receipt = nil
                return
            }
            receipt = day
        } catch {
            guard accountMatches, !Task.isCancelled else { return }
            // The reader is EXECUTE authenticated only (42501 for anon): say that, never
            // "check your connection" for a permission the viewer does not have.
            if let pg = error as? PostgrestError, pg.code == "42501" {
                loadError = "Sign in to open a day receipt"
            } else {
                loadError = ReadFailure.text(error)
            }
            NSLog("NukeCapture day receipt failed: %@", String(describing: error))
        }
        loaded = true    // flip regardless of result — stops the infinite spinner
    }
}

/// Square remote-thumbnail grid (CachedAsyncImage). Tap any cell to open a
/// full-screen viewer with a caption bar showing taken_at.
private struct RemoteThumbGrid: View {
    let photos: [DayReceipt.Photo]
    let selectedVehicleID: UUID?
    var columns: Int = 4

    @State private var selected: DayReceipt.Photo?
    @State private var visibleCount = 20

    private static let clock: DateFormatter = {
        let clock = DateFormatter()
        clock.locale = Locale(identifier: "en_US_POSIX")
        clock.timeZone = TimeZone(secondsFromGMT: 0)
        clock.dateFormat = "HH:mm:ss"
        return clock
    }()

    var body: some View {
        LazyVGrid(
            columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: columns),
            spacing: 2
        ) {
            ForEach(photos.prefix(visibleCount)) { photo in
                let time = ProfileClock.date(photo.taken_at).map { Self.clock.string(from: $0) } ?? "No time"
                let matches = selectedVehicleID != nil && selectedVehicleID == photo.vehicle_id
                Button { selected = photo } label: {
                    VStack(spacing: 3) {
                        Color(.secondarySystemFill)
                            .aspectRatio(1, contentMode: .fit)
                            .overlay {
                                CachedAsyncImage(url: NukeImage.thumb(photo.thumb ?? photo.url, width: 200)) { image in
                                    image.resizable().scaledToFill()
                                } placeholder: {
                                    Color(.secondarySystemFill)
                                }
                            }
                            .clipped()
                            .overlay {
                                if matches { Rectangle().strokeBorder(Color.accentColor, lineWidth: 2) }
                            }
                        Text(time).font(.caption2).monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Open photo")
                .accessibilityValue(matches ? "\(time), selected vehicle" : time)
            }
        }
        .fullScreenCover(item: $selected) { photo in
            PhotoFullScreenView(photo: photo)
        }
        if visibleCount < photos.count {
            let more = min(20, photos.count - visibleCount)
            Button("Show \(more) more") { visibleCount += more }
        }
    }
}

/// "2H 30M" / "45M" — matches the web day-receipt's formatMinutes.
private func formatMinutes(_ m: Int) -> String {
    let h = m / 60, mm = m % 60
    if h > 0 && mm > 0 { return "\(h)H \(mm)M" }
    if h > 0 { return "\(h)H" }
    return "\(mm)M"
}

/// Full-bleed photo viewer — black background, tap or drag-down to dismiss.
/// Evidence rail surfaces the saved analysis atoms (narrative · components ·
/// part numbers · provenance) and the intent-confirm loop (the $410 guard).
/// Renders only the atoms that exist; "Analysis pending" only when none do.
private struct PhotoFullScreenView: View {
    let photo: DayReceipt.Photo
    @Environment(\.dismiss) private var dismiss
    @FocusState private var composerFocused: Bool
    @State private var confirmedIntent: String?     // legacy: photos confirmed via the old menu
    // Owner free-text context composer — replaces the fixed-taxonomy intent menu.
    // The owner writes in their own words; the in-house agent distills the category.
    @State private var composing = false
    @State private var draft = ""
    @State private var submitting = false
    @State private var localNote: String?           // optimistic note until the day reloads
    @State private var noteError = false
    @State private var showVehicle = false          // drill to the vehicle detail
    // Pinch-zoom + pan on the image. Tap-to-dismiss is gone (it fought
    // interaction); a close button + drag-down (when not zoomed) dismiss.
    @State private var zoom: CGFloat = 1
    @State private var lastZoom: CGFloat = 1
    @State private var pan: CGSize = .zero
    @State private var lastPan: CGSize = .zero

    private var hasAtoms: Bool {
        photo.narrative != nil
            || !(photo.components ?? []).isEmpty
            || !(photo.part_numbers ?? []).isEmpty
            || photo.intent != nil
    }

    private var confirmedValue: String? {
        confirmedIntent ?? (photo.intent_confirmed == true ? photo.intent : nil)
    }

    /// The owner's own words about this frame — optimistic local note first, else
    /// whatever the day-receipt already carries. This is primary testimony.
    private var ownerNote: String? {
        if let n = localNote { return n }
        let server = photo.owner_note?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (server?.isEmpty == false) ? server : nil
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            Color.black.ignoresSafeArea()
            CachedAsyncImage(url: NukeImage.thumb(photo.url ?? photo.thumb, width: 2048)) { image in
                image
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .scaleEffect(zoom)
                    .offset(pan)
                    .gesture(
                        MagnificationGesture()
                            .onChanged { zoom = max(1, lastZoom * $0) }
                            .onEnded { _ in
                                lastZoom = zoom
                                if zoom < 1.05 {
                                    withAnimation { zoom = 1; pan = .zero }
                                    lastZoom = 1; lastPan = .zero
                                }
                            }
                    )
                    .simultaneousGesture(
                        DragGesture()
                            .onChanged { v in
                                if zoom > 1 {
                                    pan = CGSize(width: lastPan.width + v.translation.width,
                                                 height: lastPan.height + v.translation.height)
                                }
                            }
                            .onEnded { v in
                                if zoom > 1 { lastPan = pan }
                                else if v.translation.height > 60 { dismiss() }
                            }
                    )
                    .onTapGesture(count: 2) {
                        withAnimation {
                            if zoom > 1 { zoom = 1; pan = .zero; lastPan = .zero; lastZoom = 1 }
                            else { zoom = 2.5; lastZoom = 2.5 }
                        }
                    }
            } placeholder: {
                ProgressView().tint(.white)
            }

            rail
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.black.opacity(0.82))
        }
        .overlay(alignment: .topTrailing) {
            Button { dismiss() } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.title2)
                    .foregroundStyle(.white.opacity(0.7), .black.opacity(0.4))
                    .padding(12)
            }
            .accessibilityLabel("Close")
        }
    }

    @ViewBuilder private var rail: some View {
        VStack(alignment: .leading, spacing: 7) {
            if let takenAt = photo.taken_at {
                Text(takenAt)
                    .font(.caption2).monospacedDigit()
                    .foregroundStyle(.white.opacity(0.55))
            }

            // Owner's voice — primary testimony, shown first and brightest. This is
            // the source of truth; everything below is the agent's read of it.
            if let note = ownerNote {
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "quote.opening")
                        .font(.caption2).foregroundStyle(.white.opacity(0.35))
                    Text(note).font(.callout).foregroundStyle(.white)
                }
            }

            if hasAtoms {
                if let narrative = photo.narrative {
                    Text(narrative)
                        .font(ownerNote == nil ? .callout : .caption)
                        .foregroundStyle(ownerNote == nil ? .white : .white.opacity(0.6))
                }
                if let comps = photo.components, !comps.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(comps, id: \.self) { c in
                                Text(c)
                                    .font(.caption2)
                                    .padding(.horizontal, 8).padding(.vertical, 3)
                                    .overlay(Capsule().stroke(.white.opacity(0.3)))
                                    .foregroundStyle(.white.opacity(0.85))
                            }
                        }
                    }
                }
                if let parts = photo.part_numbers {
                    ForEach(parts, id: \.self) { p in
                        Label(p, systemImage: "tag")
                            .font(.caption).monospacedDigit()
                            .foregroundStyle(.white.opacity(0.85))
                    }
                }
                intentHint
                if let by = photo.analyzed_by {
                    Label("\(by)\(photo.analyzed_at.map { " · \($0.prefix(10))" } ?? "")",
                          systemImage: "checkmark.seal")
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.4))
                }
            } else if ownerNote == nil {
                Text("Analysis pending")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.4))
            }

            // The owner can always add context — even on an unanalyzed frame.
            contextRow

            // Drill to the vehicle — only when this frame is filed to one.
            vehicleRow
        }
        .sheet(isPresented: $showVehicle) {
            if let vid = photo.vehicle_id {
                VehicleDetailView(vehicleId: vid.uuidString.lowercased())
            }
        }
    }

    @ViewBuilder private var vehicleRow: some View {
        if let vid = photo.vehicle_id {
            Button {
                showVehicle = true
            } label: {
                Label("View vehicle", systemImage: "car.side")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.85))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("view-vehicle-\(vid.uuidString.lowercased())")
        }
    }

    /// The agent's read — a soft hypothesis the owner's words refine, NOT a verdict
    /// and NOT a menu. The owner authors testimony (contextRow); the in-house agent
    /// distills the category from it out-of-band. A previously menu-confirmed photo
    /// still shows its confirmed value.
    @ViewBuilder private var intentHint: some View {
        if let intent = confirmedValue ?? photo.intent {
            let confirmed = confirmedValue != nil
            if let words = PhotoReadingField.intent.words(for: intent) {
                HStack(spacing: 6) {
                    if confirmed {
                        Label("\(words) · confirmed", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                    } else {
                        Text("Inferred purpose · \(words)").foregroundStyle(.white.opacity(0.65))
                        intentConfidence
                    }
                }
                .font(.caption)
            } else {
                DisclosureGroup(confirmed ? "Confirmed purpose" : "Additional inferred purpose") {
                    Text(intent).textSelection(.enabled)
                    if !confirmed { intentConfidence }
                }
                .font(.caption).foregroundStyle(.white.opacity(0.75))
            }
        }
    }

    @ViewBuilder private var intentConfidence: some View {
        if let confidence = photo.intent_confidence {
            Text(String(format: "%.0f%%", confidence * 100))
                .font(.caption2).monospacedDigit().foregroundStyle(.white.opacity(0.55))
        }
    }

    /// The composer — the owner adds context in their own words. Replaces the fixed
    /// six-item "Why was this taken?" menu. Available on every frame, analyzed or not.
    @ViewBuilder private var contextRow: some View {
        if composing {
            VStack(alignment: .leading, spacing: 6) {
                TextField("What was happening here?", text: $draft, axis: .vertical)
                    .lineLimit(1...4)
                    .focused($composerFocused)
                    .font(.callout)
                    .foregroundStyle(.white)
                    .tint(.white)
                    .padding(8)
                    .background(.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
                HStack(spacing: 14) {
                    if noteError {
                        Text("Didn't save — try again")
                            .font(.caption2).foregroundStyle(.orange)
                    }
                    Spacer(minLength: 0)
                    Button("Cancel") { cancelCompose() }
                        .font(.caption).foregroundStyle(.white.opacity(0.6))
                    Button(submitting ? "Saving…" : "Save") { submit() }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(draftIsEmpty ? .white.opacity(0.3) : .white)
                        .disabled(submitting || draftIsEmpty)
                }
            }
            .buttonStyle(.plain)
        } else {
            Button {
                composing = true
                composerFocused = true
            } label: {
                Label(ownerNote == nil ? "Add context" : "Add to context",
                      systemImage: "text.bubble")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.85))
            }
            .buttonStyle(.plain)
        }
    }

    private var draftIsEmpty: Bool {
        draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func cancelCompose() {
        composing = false
        draft = ""
        noteError = false
        composerFocused = false
    }

    /// Land the owner's words as testimony (owner-gated add_photo_comment → a
    /// vehicle_observations comment row). Optimistic: the note shows immediately;
    /// on failure we keep the composer open with the text intact (no silent loss).
    private func submit() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        submitting = true
        noteError = false
        Task {
            do {
                _ = try await SupabaseService.client
                    .rpc("add_photo_comment",
                         params: ["p_image_id": photo.id.uuidString, "p_comment": text])
                    .execute()
                localNote = text
                draft = ""
                composing = false
                composerFocused = false
                submitting = false
            } catch {
                noteError = true
                submitting = false
                NSLog("NukeCapture add_photo_comment failed: %@", String(describing: error))
            }
        }
    }
}

// ─── Organizations: memberships with each relation's weight ────────────────────
//
// One read, `user_org_relations`: the person's memberships (organization_contributors) with the relation's weight at
// now, computed by the server from passive contributions (photos at the organization's locations, its images, timeline
// events, contractor work) and halving every 6 h. A membership is not a status: "active" was hard-coded on every row
// (owner, 2026-10-15). Only live and stalling relations show, the warmest first: "only show active orgs. its
// annoying that evening side projects surface to top billing" (owner, 2026-10-15). Each row opens the organization
// inside the app. When no relation is live or stalling, the dormant ones with a last contribution show in the server's
// order (most recent first), so a day off does not empty the section; it renders nothing only when none has one.
struct OrgAffiliationsSection: View {
    let rows: [Row]
    let failureText: String?

    struct Row: Decodable, Identifiable {
        let organization_id: String
        let name: String?
        let type: String?
        let role: String?
        let start_date: String?
        let relation: OrgPage.Relation
        var id: String { organization_id + (role ?? "") }
    }
    private struct Payload: Decodable { let relations: [Row] }

    var body: some View {
        if !rows.isEmpty {
                Section {
                    ForEach(rows) { r in
                        NavigationLink {
                            OrganizationView(orgId: r.organization_id, fallbackName: r.name)
                        } label: { row(r) }
                    }
                } header: {
                    Text("Organizations · \(rows.count)")
                } footer: {
                    Text(Self.footer(rows))
                        .font(.caption2).foregroundStyle(.secondary)
                }
            } else if let failureText {
                Section("Organizations") {
                    Text("Couldn't load. \(failureText)").font(.footnote).foregroundStyle(.secondary)
                }
            }
    }

    @ViewBuilder private func row(_ r: Row) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(r.name ?? "Organization").font(.subheadline.weight(.medium))
                Text([r.role.map(Self.words), r.type?.replacingOccurrences(of: "_", with: " ")]
                        .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                HStack(spacing: 4) {
                    Circle().fill(RelationWeight.color(r.relation)).frame(width: 6, height: 6)
                    Text(RelationWeight.word(r.relation)).font(.caption.weight(.semibold))
                }
                Text(Self.lastContribution(r.relation))
                    .font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
            }
        }
        .contentShape(Rectangle())
    }

    /// The footer says what the list is: warm relations only, or the dormant fallback.
    static func footer(_ rows: [Row]) -> String {
        let warmth = "A relation is kept warm by contributions, such as photos taken at the business, and goes dormant a day after the last one."
        if !rows.isEmpty && rows.allSatisfy({ $0.relation.state == "live" || $0.relation.state == "stalling" }) {
            return "Live and stalling relations, warmest first. " + warmth
        }
        return "None is live or stalling now; these are dormant, most recent contribution first. " + warmth
    }

    /// The reader looks back 48 h: a missing date is unknown, not "nothing".
    static func lastContribution(_ r: OrgPage.Relation) -> String {
        RelationWeight.ago(r.last_contribution_at) ?? "last contribution unknown"
    }

    private static func words(_ s: String) -> String {
        s.split(separator: "_").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
    }

    /// Live and stalling relations only, warmest first (the server orders by weight).
    static func load(userId: String) async throws -> [Row] {
        let payload: Payload = try await SupabaseService.client
            .rpc("user_org_relations", params: ["p_user_id": userId])
            .execute().value
        let warm = payload.relations.filter { $0.relation.state == "live" || $0.relation.state == "stalling" }
        if !warm.isEmpty { return warm }
        return payload.relations.filter { $0.relation.last_contribution_at != nil }
    }
}
