// NukeCaptureApp.swift — @main entry point.
//
// Responsibilities:
//   1. Register the BGAppRefreshTask handler (id ag.nuke.capture.refresh)
//      BEFORE app launch finishes — Apple requires registration during
//      launch, so it lives in App.init().
//   2. Schedule the next refresh whenever the app backgrounds.
//   3. Sync on every foreground (scenePhase .active) — iOS gives no daemon,
//      so foreground + periodic background refresh is the heartbeat. The
//      common path is the honest one: the owner takes photos at the shop,
//      opens the app (or iOS wakes it within hours), photos upload.
//   4. Route: signed out on a fresh install → WelcomeView (once; its "Look around
//      first" flips exploreMode), signed out otherwise → SignInView (the
//      constellation; its "Look around first" path flips exploreMode),
//      exploring → MainTabView (read-only Map + profile search), signed in + ignition pending → IgnitionView (first-run
//      full-library scan), signed in + ignition complete → MainTabView
//      (MAP · PROFILE · TODAY).

import Photos
import SwiftUI
import BackgroundTasks

/// UIKit's door for the background upload session: when iOS relaunches the app because transfers
/// finished with it closed, this hands the completion to the uploader, which inserts the rows first.
final class CaptureAppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, handleEventsForBackgroundURLSession identifier: String,
                     completionHandler: @escaping () -> Void) {
        guard identifier == Config.uploadSessionID else { completionHandler(); return }
        Task { @MainActor in
            BackgroundUploader.shared.attachRelaunchCompletion(completionHandler)
            await BackgroundUploader.shared.resume()
        }
    }
}

@main
struct NukeCaptureApp: App {
    @UIApplicationDelegateAdaptor(CaptureAppDelegate.self) private var appDelegate
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var session = SessionStore()
    /// Ignition phase drives the denied-grant detour (below).
    @ObservedObject private var ignition = IgnitionEngine.shared
    /// Flipped by IgnitionEngine when the first-run sequence completes.
    @AppStorage(IgnitionEngine.completeKey) private var ignitionComplete = false
    @ObservedObject private var sharing = PhotoSharing.shared
    @State private var openReads = OpenReads()
    /// The constellation's Explore path — the app without auth (read-only
    /// Map + profile search). Cleared by the Profile tab's Sign In door.
    @AppStorage("exploreMode") private var exploreMode = false
    /// The first-launch welcome has been seen (or the user signed in). See WelcomeGate.
    @AppStorage(WelcomeGate.seenKey) private var welcomeSeen = false

    init() {
        // Must happen during launch: registering after didFinishLaunching
        // returns is a runtime error. SwiftUI App.init() runs early enough.
        Self.registerBackgroundRefresh()
        Self.registerBackgroundBackfill()
        Self.registerRecentUploads()
        #if DEBUG
        WorkLiveActivitySample.startIfAsked()
        ExploreBrowseDensity.startFixtureRunOneAcross(fixtureRun: FixtureBackend.isActive)
        #endif
        // The removed "What brings you here?" screen left its answers on the phone: clear them once.
        LegacyPersonaCleanup.run()
        // Existing installs ran the pre-ignition app: they keep the
        // hardcoded shop gate and skip ignition entirely.
        if SyncEngine.hasExistingWatermark,
           !UserDefaults.standard.bool(forKey: IgnitionEngine.completeKey) {
            UserDefaults.standard.set(true, forKey: IgnitionEngine.completeKey)
        }
    }

    var body: some Scene {
        WindowGroup {
            Group {
                #if DEBUG
                // Dev screenshot deep-link: NUKE_DEBUG_VEHICLE_ID=<uuid> roots the
                // app on that vehicle's profile so the build→screenshot→critique
                // loop lands deterministically on the page under work (no fragile
                // coordinate-tapping). DEBUG builds only; never ships.
                if let dbgCohort = ProcessInfo.processInfo.environment["NUKE_DEBUG_COHORT"],
                   !dbgCohort.isEmpty {
                    // NUKE_DEBUG_COHORT="year|make|model" roots on the cohort terminal
                    // so the screenshot loop lands on it without tab/tap navigation.
                    DebugCohortDeepLink(spec: dbgCohort)
                } else if ProcessInfo.processInfo.environment["NUKE_DEBUG_SCREEN"] == "welcome" {
                    // The first-launch welcome alone (UI test + screenshot loop). DEBUG only.
                    WelcomeView()
                } else if ProcessInfo.processInfo.environment["NUKE_DEBUG_SCREEN"] == "explore" {
                    // Explore is anon/self-contained (its own NavigationStack) — root
                    // straight on it for the market-pulse screenshot. DEBUG only.
                    ExploreView()
                } else if ProcessInfo.processInfo.environment["NUKE_DEBUG_SCREEN"] == "workbench" {
                    TradingCardWorkbench()
                } else if ProcessInfo.processInfo.environment["NUKE_DEBUG_SCREEN"] == "emblems" {
                    GlassEmblemSheet()
                } else if ProcessInfo.processInfo.environment["NUKE_DEBUG_SCREEN"] == "cards" {
                    // One live lot's printed card, pinned frame, optional zone map (DebugCardHost). DEBUG only.
                    DebugCardHost()
                } else if ProcessInfo.processInfo.environment["NUKE_DEBUG_SCREEN"] == "instagram-row" {
                    // Connected accounts with the Social row shown (no server probe). DEBUG only.
                    NavigationStack { ConnectedAccountsView() }
                } else if ProcessInfo.processInfo.environment["NUKE_DEBUG_SCREEN"] == "instagram-connected" {
                    // The Connect Instagram end sheet over Connected accounts, from a fixture return URL
                    // (InstagramConnect.swift). DEBUG only.
                    NavigationStack { ConnectedAccountsView() }
                        .sheet(isPresented: .constant(true)) {
                            InstagramConnectedSheet(outcome: .init(url: URL(string:
                                "ag.nuke.capture://instagram-connected?instagram=connected&handle=fixture_handle&posts=12")!))
                        }
                } else if ProcessInfo.processInfo.environment["NUKE_DEBUG_SCREEN"] == "foils" {
                    // Every card finish on one car (CardFoil.swift). DEBUG only.
                    NavigationStack { FoilGalleryView() }
                } else if ProcessInfo.processInfo.environment["NUKE_DEBUG_SCREEN"] == "photo-load" {
                    DebugPhotoLoadHost()
                } else if ProcessInfo.processInfo.environment["NUKE_DEBUG_SCREEN"] == "app" {
                    DebugAppDeepLink()
                } else if let org = ProcessInfo.processInfo.environment["NUKE_DEBUG_ACTOR_ORG"], !org.isEmpty {
                    // NUKE_DEBUG_ACTOR_ORG=<uuid> roots on that organization's actor document (DEBUG only).
                    NavigationStack { ActorProfileView(route: ActorRoute(kind: "organization", id: org, name: nil)) }
                } else if let dbgDay = ProcessInfo.processInfo.environment["NUKE_DEBUG_DAY"], !dbgDay.isEmpty,
                          let dbgDayUser = ProcessInfo.processInfo.environment["NUKE_DEBUG_DAY_USER"], !dbgDayUser.isEmpty {
                    // NUKE_DEBUG_DAY=yyyy-MM-dd + NUKE_DEBUG_DAY_USER=<uuid> roots on that day's receipt
                    // for that profile as the current session: anon unless one was injected. Verifies the
                    // viewer-dependent money rule. No default account: name the profile under test.
                    DayReceiptView(userId: dbgDayUser, date: dbgDay)
                } else if ProcessInfo.processInfo.environment["NUKE_DEBUG_SCREEN"] == "profile" {
                    DebugProfileDeepLink()
                } else if ProcessInfo.processInfo.environment["NUKE_DEBUG_SCREEN"] == "garage" {
                    DebugGarageDeepLink()
                } else if ProcessInfo.processInfo.environment["NUKE_DEBUG_SCREEN"] == "today" {
                    DebugTodayDeepLink()
                } else if ProcessInfo.processInfo.environment["NUKE_DEBUG_SCREEN"] == "work" {
                    // The Work console over the live readers, as whoever the Keychain holds.
                    WorkConsoleView(showCapture: MainTabView.currentPhotoGrant())
                } else if let dbgJob = ProcessInfo.processInfo.environment["NUKE_DEBUG_JOB_ID"], !dbgJob.isEmpty {
                    NavigationStack {
                        ScrollViewReader { proxy in
                            JobView(workOrderId: dbgJob)
                                .task {
                                    guard let target = ProcessInfo.processInfo.environment["NUKE_DEBUG_SCROLL_TO"] else { return }
                                    // The section exists only once its readers load, which is slower on CI runners.
                                    for delay in [8, 6, 6] {
                                        try? await Task.sleep(for: .seconds(delay))
                                        proxy.scrollTo(target, anchor: .top)
                                    }
                                }
                        }
                    }
                } else if let dbgStatement = ProcessInfo.processInfo.environment["NUKE_DEBUG_STATEMENT_VEHICLE"], !dbgStatement.isEmpty {
                    NavigationStack { VehicleStatementView(vehicleId: dbgStatement) }
                } else if let dbgPlan = ProcessInfo.processInfo.environment["NUKE_DEBUG_WORK_PLAN"], !dbgPlan.isEmpty {
                    // "Plan the work" for one listed vehicle, over the live reader (no photos).
                    NavigationStack {
                        ScrollViewReader { proxy in
                            WorkPlanEstimateView(vehicleId: dbgPlan)
                                .task {
                                    guard let target = ProcessInfo.processInfo.environment["NUKE_DEBUG_SCROLL_TO"] else { return }
                                    try? await Task.sleep(for: .seconds(6))
                                    proxy.scrollTo(target, anchor: .top)
                                }
                        }
                    }
                } else if let dbgFacility = ProcessInfo.processInfo.environment["NUKE_DEBUG_FACILITY"], !dbgFacility.isEmpty {
                    // A shop's space, equipment and licenses alone, over the live reader (no photos).
                    NavigationStack { FacilityView(organizationId: dbgFacility) }
                } else if ProcessInfo.processInfo.environment["NUKE_DEBUG_SCREEN"] == "provider-setup" {
                    NavigationStack { ProviderSetupView() }
                } else if let dbgOrg = ProcessInfo.processInfo.environment["NUKE_DEBUG_ORG"], !dbgOrg.isEmpty {
                    NavigationStack { OrganizationView(orgId: dbgOrg) }
                } else if ProcessInfo.processInfo.environment["NUKE_DEBUG_JOBS_LOOKING"] == "1" {
                    // Work's "Jobs looking for someone" alone, over the live reader (no capture photos).
                    DebugJobsLookingHost()
                } else if let dbgProvider = ProcessInfo.processInfo.environment["NUKE_DEBUG_PROVIDER"], !dbgProvider.isEmpty {
                    // The provider face alone (no identity header, garage or photos), over the live readers.
                    NavigationStack {
                        ScrollViewReader { proxy in
                            List { ProviderFaceSection(userId: dbgProvider, showSubject: true) }
                                .navigationTitle("Provider")
                                .navigationBarTitleDisplayMode(.inline)
                                .task {
                                    guard let target = ProcessInfo.processInfo.environment["NUKE_DEBUG_SCROLL_TO"] else { return }
                                    try? await Task.sleep(for: .seconds(8))
                                    proxy.scrollTo(target, anchor: .top)
                                }
                        }
                    }
                } else if let dbgWork = ProcessInfo.processInfo.environment["NUKE_DEBUG_VEHICLE_WORK"], !dbgWork.isEmpty {
                    // The vehicle page's Work card alone, over the live reader, without the page's photos.
                    NavigationStack {
                        ScrollView {
                            VehicleWorkSection(vehicleId: dbgWork)
                                .environment(\.vehicleListingContext, ProcessInfo.processInfo.environment["NUKE_DEBUG_LISTING"] == "1")
                                .padding(.top, 12)
                        }
                            .background(Color(.systemGroupedBackground))
                            .navigationTitle("Vehicle work")
                            .navigationBarTitleDisplayMode(.inline)
                    }
                } else if ProcessInfo.processInfo.environment["NUKE_DEBUG_SCREEN"] == "days" {
                    // Days + the day receipt are entirely LocalStore — anon, no session.
                    LibraryDaysView()
                } else if ProcessInfo.processInfo.environment["NUKE_DEBUG_SCREEN"] == "photo-days" {
                    // Photo days from the simulator's own library, anon, no session, nothing sent.
                    // NUKE_DEBUG_SITE=lat,lon,radiusMeters stands in for one confirmed site.
                    NavigationStack { PhotoDaysScreen(sites: DebugPhotoDaysSite.sites) }
                } else if ProcessInfo.processInfo.environment["NUKE_DEBUG_SCREEN"] == "ignition-days" {
                    // The first run's photo-days step over the simulator's library: no session, no site write,
                    // and Continue does nothing (IgnitionEngine.debugShowDays).
                    IgnitionView()
                        .onAppear { IgnitionEngine.shared.debugShowDays(sites: DebugPhotoDaysSite.sites) }
                } else if ProcessInfo.processInfo.environment["NUKE_DEBUG_SCREEN"] == "library" {
                    // Actual on-device sources and album passes; no injected account.
                    LibraryView()
                } else if ProcessInfo.processInfo.environment["NUKE_DEBUG_SCREEN"] == "signdays" {
                    DebugScreenDeepLink()
                } else if let dbgVehicle = ProcessInfo.processInfo.environment["NUKE_DEBUG_VEHICLE_ID"],
                   !dbgVehicle.isEmpty {
                    DebugVehicleDeepLink(
                        vehicleId: dbgVehicle,
                        field: ProcessInfo.processInfo.environment["NUKE_DEBUG_PROVENANCE_FIELD"]
                    )
                } else {
                    rootView
                }
                #else
                rootView
                #endif
            }
            #if DEBUG
            .overlay(alignment: .bottomTrailing) {
                if FixtureBackend.isActive && ProcessInfo.processInfo.environment["NUKE_FIXTURE_SUPERSEDE_LABOR"] == "1" {
                    Button("Supersede fixture judgment") { FixtureBackend.supersedeLaborJudgment() }
                        .accessibilityIdentifier("fixture.supersede-labor")
                }
            }
            #endif
            .modifier(VehicleSavePresenter())
            .environmentObject(session)
            .onOpenURL(perform: handleOpenURL)
            #if DEBUG
            .overlay(alignment: .topLeading) { if FixtureBackend.isActive { FixtureWriteLogOverlay() } }
            .overlay(alignment: .bottomLeading) {
                // What iOS itself says about the library, for the guest tests: an alert XCTest dismissed still changes this.
                if FixtureBackend.isActive, ProcessInfo.processInfo.environment["NUKE_FIXTURE_GUEST"] == "1" {
                    TimelineView(.periodic(from: .now, by: 1)) { _ in
                        Color.clear.frame(width: 1, height: 1)
                            .accessibilityElement()
                            .accessibilityIdentifier("fixture.photos")
                            .accessibilityLabel(["undecided", "restricted", "denied", "full", "limited"][safe: PHPhotoLibrary.authorizationStatus(for: .readWrite).rawValue] ?? "other")
                    }
                }
            }
            .overlay(alignment: .topTrailing) {
                if FixtureBackend.isActive && ProcessInfo.processInfo.environment["NUKE_FIXTURE_SWITCH_ACCOUNT"] == "1" {
                    Button("Switch fixture account") {
                        FixtureBackend.switchFixtureAccount()
                        session.refreshViewerId()
                        session.isSignedIn = true
                    }
                    .accessibilityIdentifier("fixture.switch-account")
                    .accessibilityValue(session.viewerId ?? "visitor")
                    .buttonStyle(.borderedProminent)
                    .padding(.top, 48).padding(.trailing, 8)
                }
            }
            #endif
        }
        .onChange(of: scenePhase) { _, phase in
            #if DEBUG
            // Fixture runs (UI tests) start no sync, photo-library or background work.
            if FixtureBackend.isActive { return }
            #endif
            let returned = openReads.shouldRead(on: phase)
            switch phase {
            case .active:
                LocalStore.shared.interruptReclaim()
                // Back from Settings with the grant now on? Re-arm ignition
                // (retryAfterSettings no-ops unless phase == .denied).
                if session.isSignedIn, returned { Task { await sharing.refresh() } }
                if session.isSignedIn, !ignitionComplete, sharing.state == .library {
                    Task { await IgnitionEngine.shared.retryAfterSettings() }
                }
                // Retry geocoding any sites still holding SITE-serial names.
                SiteStore.shared.geocodeStaleSerials()
                // Foreground sync — only once ignition is done. During the
                // scan NOTHING may upload (the UPLOADED 0 gauge is real).
                guard session.isSignedIn, ignitionComplete else { return }
                // A "Re-scan my library" asked for on the website: claim it, re-arm ignition the way
                // the Account button does, and let the next pass close it with its summary.
                Task {
                    if await CaptureLedgerReporter.shared.claimRescan() != nil {
                        SyncEngine.shared.resetForReignition()
                        ignitionComplete = false
                    }
                }
                LibraryIngest.shared.syncAlbumsOnOpen()
                // BUG #1 defect (c): book the processing-task drain the moment
                // we learn work exists — not only on .background. If on-site
                // photos are owed (backfill queue or fresh captures), the drain
                // is scheduled now so it can run with the screen off later.
                Task {
                    await SyncEngine.shared.start()
                    if SyncEngine.shared.backfillRemaining > 0 {
                        Self.scheduleBackgroundBackfill()
                    }
                    // File what the owner's albums already say (no image reading, so it is cheap
                    // enough for the foreground); serial reads wait for the charging job.
                    await AttributionEngine.shared.runAutomatic(limit: 500, ocrBudget: 0)
                }
                // Freshen the local store from the newest photos' true EXIF so the day
                // receipt renders offline. DEFERRED + low-priority + small: the head pass
                // loads ORIGINAL bytes through the same PHImageManager the live blur
                // classifier uses for thumbnails, so running it eagerly on launch starved
                // blur/hide (it became unreliable). Let the visible grid classify first,
                // keep this a small freshen; the deep backlog is the BGProcessingTask's job.
                Task(priority: .background) {
                    try? await Task.sleep(for: .seconds(3))
                    // The source record starts at intake, before opening Profile.
                    // A warm phone does none of it: the charging job carries the library.
                    guard !SyncEngine.deviceWarm else { return }
                    await LibraryStore.shared.refreshAlbums()
                    // What that read just recorded; the backlog has its own turn above.
                    await LibraryIngest.shared.syncNativeAlbums()
                    // The album review reads originals with OCR (seconds per photo): only while
                    // charging at a nominal temperature, never as a cost of opening the app.
                    if LibraryIngest.mayReviewInForeground {
                        await LibraryIngest.shared.runAlbumReview(budget: 24)
                        // Already gated to charging at nominal temperature; files the reads just made.
                        await AttributionEngine.shared.run(limit: 500, ocrBudget: 0)
                    }
                    await LibraryIngest.shared.runHeadPass(limit: 300)
                    await LibraryIngest.shared.compactAlbumHistory(limit: 3)
                }
                if !LibraryIngest.shared.backlogComplete {
                    Self.scheduleBackgroundBackfill()
                }
            case .background:
                // Ask iOS to wake us later. The system decides when (earliest
                // 15 min out; in practice it learns usage patterns).
                Self.scheduleBackgroundRefresh()
                Self.scheduleBackgroundBackfill()
                // Recent work left behind (a budget stop, transfers in flight) does not wait for a
                // charger: the recent-window task needs only a network.
                if SyncEngine.shared.foregroundBudgetReached || BackgroundUploader.shared.queuedCount > 0
                    || BackgroundUploader.shared.inFlightCount > 0 {
                    Self.scheduleRecentUploads()
                }
            default:
                break
            }
        }
    }

    /// The Shortcuts door (README, "Land as taken"): `ag.nuke.capture://sync` runs a pass now. A
    /// personal automation "When Camera is closed → Open Nuke" opens this URL, so a frame uploads
    /// the moment the shutter is put away, with no tap in the app.
    private func handleOpenURL(_ url: URL) {
        // The photo-work Live Activity's tap: open the per-photo list (MainTabView presents it).
        if WorkProgressRoute.handles(url) {
            if session.isSignedIn { WorkProgressRoute.shared.showList = true }
            return
        }
        guard url.scheme == Config.oauthRedirectURL.scheme, url.host == Config.syncURLHost else { return }
        guard session.isSignedIn, ignitionComplete else { return }
        Task { await SyncEngine.shared.start() }
    }

    /// `-DebugBypassAuth` walks the first run with no account, so no server answer can ever arrive for it.
    private static var bypassesAuth: Bool {
        #if DEBUG
        return ProcessInfo.processInfo.arguments.contains("-DebugBypassAuth")
        #else
        return false
        #endif
    }

    /// The normal root routing (extracted so the DEBUG deep-link can bypass it).
    @ViewBuilder private var rootView: some View {
        Group {
            if session.isSignedIn {
                    if sharing.state != .library, !Self.bypassesAuth {
                        GuestRoot(sharing: sharing)
                            #if DEBUG
                            .task {  // the guest UI test: a person who has given full access elsewhere in the app
                                if ProcessInfo.processInfo.environment["NUKE_FIXTURE_ASK_LIBRARY"] == "1" {
                                    _ = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
                                    LibraryStore.shared.readIfAllowed()
                                }
                            }
                            #endif
                    } else if ignitionComplete {
                        MainTabView()
                    } else if ignition.phase == .denied {
                        // Photos denied is NOT a dead end: capture is one
                        // grant, not the app. The world (Map + Profile)
                        // stays; Today stays hidden (no grant); Photos·Off
                        // + Settings live in the Account sheet. Granting in
                        // Settings re-arms ignition (scenePhase below).
                        MainTabView()
                    } else {
                        IgnitionView()
                    }
                } else if exploreMode {
                    // Explore: the populated world, read-only. No Today tab
                    // (no grant), Sign In one tap away in Profile.
                    MainTabView()
                } else if WelcomeGate.shouldShow(seen: welcomeSeen, signedIn: false, exploring: false, skip: Self.skipsWelcome) {
                    // Fresh install: say what the app is before asking for anything.
                    WelcomeView()
                } else {
                    SignInView()
                }
        }
        // Ask on every open: the stored answer drew the first screen, and the person may have changed it elsewhere.
        .task(id: session.viewerId) {
            guard session.viewerId != nil else { return }
            openReads.started()
            await sharing.refresh()
        }
        // Signed in by any route (Apple, email, a restored session) means the welcome is done;
        // signing out later lands on SignInView, not the tour.
        .onChange(of: session.isSignedIn, initial: true) { _, signedIn in
            if signedIn { welcomeSeen = true }
        }
    }

    /// UI-test / fixture launches never see the welcome.
    private static var skipsWelcome: Bool {
        #if DEBUG
        return WelcomeGate.launchSkips(arguments: ProcessInfo.processInfo.arguments, fixtureActive: FixtureBackend.isActive)
        #else
        return false
        #endif
    }

    // ─── BGTaskScheduler plumbing ────────────────────────────────────────────

    private static func registerBackgroundRefresh() {
        BGTaskScheduler.shared.register(
            forTaskWithIdentifier: Config.refreshTaskID,
            using: nil
        ) { task in
            guard let refreshTask = task as? BGAppRefreshTask else {
                task.setTaskCompleted(success: false)
                return
            }
            handleBackgroundRefresh(refreshTask)
        }
    }

    private static func handleBackgroundRefresh(_ task: BGAppRefreshTask) {
        // Always re-arm first — if this run is killed, the next one is booked.
        scheduleBackgroundRefresh()

        let work = Task { @MainActor in
            let success = await SyncEngine.shared.sync(trigger: .refresh)
            await BackgroundUploader.shared.resumeAndSettle()
            task.setTaskCompleted(success: success)
        }

        // ~30 s budget. On expiration, cancel the loop — SyncEngine checks
        // Task.isCancelled per asset and stops cleanly; the watermark won't
        // advance, so unfinished assets retry next wake.
        task.expirationHandler = {
            work.cancel()
        }
    }

    private static func scheduleBackgroundRefresh() {
        let request = BGAppRefreshTaskRequest(identifier: Config.refreshTaskID)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60)
        do {
            try BGTaskScheduler.shared.submit(request)
        } catch {
            // Duplicate submissions and simulator unsupported-errors are
            // expected; log, never crash over scheduling.
            NSLog("NukeCapture: BG refresh submit failed: %@", String(describing: error))
        }
    }

    // ─── BGProcessingTask: backfill drain ────────────────────────────────────
    // Processing tasks get longer budgets than refresh tasks (~minutes vs ~30 s)
    // and can require power + network — the right vehicle for a 32 K-photo drain.

    private static func registerBackgroundBackfill() {
        BGTaskScheduler.shared.register(
            forTaskWithIdentifier: Config.backfillTaskID,
            using: nil
        ) { task in
            guard let processingTask = task as? BGProcessingTask else {
                task.setTaskCompleted(success: false)
                return
            }
            handleBackgroundBackfill(processingTask)
        }
    }

    private static func handleBackgroundBackfill(_ task: BGProcessingTask) {
        // Re-arm before doing any work — if this run is killed, next one is booked.
        scheduleBackgroundBackfill()

        let work = Task { @MainActor in
            // Every step asks first: iOS may have ended the job, or the phone got too hot.
            @MainActor func mayGoOn() -> Bool { !Task.isCancelled && !SyncEngine.deviceTooHotOrLow }
            let ingest = LibraryIngest.shared
            // Albums first: at most 32 small requests of what is already recorded. Then a little conversion.
            if mayGoOn() { await ingest.sendNativeAlbums(budget: 32) }
            await ingest.compactAlbumHistory(limit: 10)
            // New photos before the library. BUG #1: this job is the real drain organ: sync() (new on-site
            // photos) and drainBackfill() (history) until empty, on un-metered Wi-Fi.
            var drained = false
            if mayGoOn() {
                drained = await SyncEngine.shared.drainUntilEmpty(requireWiFi: Config.backfillRequiresWiFi)
            }
            // Index the library into the local store, resumable by its own cursor. Bounded in time here:
            // its reads can fill the whole job, and the steps below then never ran.
            var batchDone = true
            if mayGoOn() { batchDone = await ingest.runBackfillBatch(timeLimit: 120) }
            // On-device Vision tags up to vehicle_images (exif-uuid bridge).
            if mayGoOn() { await LocalTagPush.run() }
            // Send the day's freshly uploaded photos to their vehicle. The upload backlog has priority; fresh
            // reads use LibraryIngest's original-byte reader and are kept for later zero-OCR passes.
            var identityDone = false
            if mayGoOn() {
                identityDone = await BackgroundUploader.shared.drainIdentityFollowups(ocrBudget: 200, background: true)
            }
            if mayGoOn() { await ingest.compactAlbumHistory(limit: 50, reclaim: true) }
            if !identityDone, mayGoOn() { await AttributionEngine.shared.run(limit: 500, ocrBudget: 200) }
            // What the time limit left of the library.
            if !batchDone, mayGoOn() { await ingest.runBackfillBatch() }
            // Reschedule when work remains — the upload queue still has assets, the
            // drain bailed early (metered link / paused / cancelled), or the
            // local-store backlog isn't fully indexed yet.
            if SyncEngine.shared.backfillRemaining > 0 || !drained || !LibraryIngest.shared.backlogComplete {
                scheduleBackgroundBackfill()
            }
            task.setTaskCompleted(success: drained)
        }

        task.expirationHandler = {
            // Cancel the drain loop; the persisted queue keeps the remainder.
            work.cancel()
        }
    }

    /// Schedule the backfill drain processing task.
    /// Safe to call multiple times; duplicate submissions are logged and ignored.
    static func scheduleBackgroundBackfill() {
        let request = BGProcessingTaskRequest(identifier: Config.backfillTaskID)
        request.requiresExternalPower = true
        request.requiresNetworkConnectivity = true
        do {
            try BGTaskScheduler.shared.submit(request)
        } catch {
            NSLog("NukeCapture: BG backfill submit failed: %@", String(describing: error))
        }
    }

    // ─── BGProcessingTask: the recent window, no charger ─────────────────────
    // The backfill task waits for power and Wi-Fi, which is right for 32 K old photos and wrong for
    // the frame shot an hour ago. This task asks only for a network: one sync pass (the last three
    // days lead it, newest first) and the upload queue's resume. Booked whenever a pass leaves recent
    // work behind (SyncEngine.sync) and on every background transition with transfers owed.

    private static func registerRecentUploads() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: Config.recentTaskID, using: nil) { task in
            guard let processingTask = task as? BGProcessingTask else {
                task.setTaskCompleted(success: false)
                return
            }
            handleRecentUploads(processingTask)
        }
    }

    private static func handleRecentUploads(_ task: BGProcessingTask) {
        let work = Task { @MainActor in
            let clean = await SyncEngine.shared.sync(trigger: .recentUploads)
            await BackgroundUploader.shared.resumeAndSettle()
            if !clean || BackgroundUploader.shared.queuedCount > 0 { scheduleRecentUploads() }
            task.setTaskCompleted(success: clean)
        }
        task.expirationHandler = { work.cancel() }
    }

    static func scheduleRecentUploads() {
        let request = BGProcessingTaskRequest(identifier: Config.recentTaskID)
        request.requiresExternalPower = false
        request.requiresNetworkConnectivity = true
        request.earliestBeginDate = Date(timeIntervalSinceNow: 60)
        do {
            try BGTaskScheduler.shared.submit(request)
        } catch {
            NSLog("NukeCapture: BG recent submit failed: %@", String(describing: error))
        }
    }
}

/// Watches supabase-swift's auth state stream so the root view flips between
/// SignInView and TodayView the moment sign-in/out/deletion completes.
@MainActor
final class SessionStore: ObservableObject {
    @Published var isSignedIn: Bool = SupabaseService.currentUserId != nil
    /// Publish identity changes even when both the old and new sessions are signed in.
    @Published private(set) var viewerId: String? = SupabaseService.currentUserId

    func refreshViewerId(invalidateReview: Bool = false) {
        AttributionEngine.shared.refreshConfirmationAccount(invalidate: invalidateReview)
        viewerId = SupabaseService.currentUserId
    }

    private var watcher: Task<Void, Never>?

    init() {
        #if DEBUG
        // Simulator walk-through bypass: `-DebugBypassAuth` fakes a signed-in
        // session so the ignition UI can be exercised without a real
        // account. DEBUG builds only; uploads still fail closed (no JWT).
        if ProcessInfo.processInfo.arguments.contains("-DebugBypassAuth") {
            isSignedIn = true
            return
        }
        #endif
        watcher = Task { [weak self] in
            // Restore the Keychain session (currentUser is only populated
            // after the SDK loads/refreshes it once).
            _ = try? await SupabaseService.client.auth.session
            self?.refreshViewerId()
            self?.isSignedIn = SupabaseService.currentUserId != nil

            // Then follow every subsequent auth event.
            for await (event, session) in SupabaseService.client.auth.authStateChanges {
                // A queued logout or intervening account still ends a review even
                // if the SDK already reports the original user again.
                let changed = session.map { $0.user.id.uuidString.lowercased() != self?.viewerId } ?? false
                self?.refreshViewerId(invalidateReview: changed || event == .signedOut || event == .userDeleted)
                self?.isSignedIn = SupabaseService.currentUserId != nil
            }
        }
    }

    deinit {
        watcher?.cancel()
    }
}

#if DEBUG
/// Local-only image failure and replacement for the UI-test fixture.
private struct DebugPhotoLoadHost: View {
    private static let unavailable = URL(string: "http://127.0.0.1:1/unavailable.png")!
    private static let working = URL(string: "data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+/l1sAAAAASUVORK5CYII=")!
    @State private var url = unavailable
    var body: some View {
        VStack(spacing: 20) {
            NukePhoto(url: url).frame(width: 240, height: 180)
            NukePhoto(url: url, emptyIcon: "person").frame(width: 28, height: 28).clipShape(Circle())
            Button("Use working photo") { url = Self.working }
            Button("Use unavailable photo") { url = Self.unavailable }
        }
    }
}

/// Screenshot-loop deep link. Optionally injects a real session (so owner-gated
/// surfaces — ASSET window, investment proof, CONFIRM — render as the actual
/// owner) BEFORE showing the vehicle. Tokens come from NUKE_DEBUG_ACCESS_TOKEN /
/// NUKE_DEBUG_REFRESH_TOKEN, minted out-of-band. DEBUG only; never ships.
private struct DebugVehicleDeepLink: View {
    let vehicleId: String
    let field: String?
    @State private var ready = false
    @State private var vehiclePresented = false

    private var usesPresentation: Bool {
        ProcessInfo.processInfo.environment["NUKE_DEBUG_PRESENT_VEHICLE"] == "1"
    }

    var body: some View {
        Group {
            if ready {
                if usesPresentation {
                    Button("Open vehicle") { vehiclePresented = true }
                        .accessibilityIdentifier("debug.open-vehicle")
                        .sheet(isPresented: $vehiclePresented) {
                            VehicleDetailView(vehicleId: vehicleId, debugOpenField: field)
                        }
                } else {
                    VehicleDetailView(vehicleId: vehicleId, debugOpenField: field)
                }
            } else {
                Color(.systemBackground).overlay { ProgressView() }
            }
        }
        // NUKE_DEBUG_ORIENTATION=landscape: a large phone in landscape is the regular-width stand-in for the
        // card | data split when no unfolded device is at hand.
        .task { ExploreDebugOrientation.apply() }
        .task {
            let env = ProcessInfo.processInfo.environment
            if let at = env["NUKE_DEBUG_ACCESS_TOKEN"], !at.isEmpty,
               let rt = env["NUKE_DEBUG_REFRESH_TOKEN"], !rt.isEmpty,
               SupabaseService.currentUserId == nil {
                do {
                    _ = try await SupabaseService.client.auth.setSession(accessToken: at, refreshToken: rt)
                } catch {
                    NSLog("NukeCapture DEBUG setSession failed: %@", String(describing: error))
                }
                NSLog("NukeCapture DEBUG session injected: currentUserId=%@",
                      SupabaseService.currentUserId ?? "nil")
            }
            ready = true
            if usesPresentation { vehiclePresented = true }
        }
    }
}

/// NUKE_DEBUG_JOBS_LOOKING=1 → the open-requests section alone, read live. DEBUG only.
private struct DebugJobsLookingHost: View {
    @State private var open: JobLoad<OpenRequirements> = .loading
    var body: some View {
        NavigationStack {
            List { JobsLookingSection(open: open) }
                .navigationTitle("Work")
                .navigationBarTitleDisplayMode(.inline)
                .task { open = await OfferReaders.openRequirements() }
        }
    }
}

/// Screenshot-loop deep link for the day-confirm surface.
/// NUKE_DEBUG_SCREEN=signdays → roots the app on WorkDaySignView (authed). DEBUG only.
private struct DebugScreenDeepLink: View {
    @State private var ready = false
    var body: some View {
        Group {
            if ready {
                NavigationStack { WorkDaySignView() }
            } else {
                Color(.systemBackground).overlay { ProgressView() }
            }
        }
        .task {
            let env = ProcessInfo.processInfo.environment
            if let at = env["NUKE_DEBUG_ACCESS_TOKEN"], !at.isEmpty,
               let rt = env["NUKE_DEBUG_REFRESH_TOKEN"], !rt.isEmpty,
               SupabaseService.currentUserId == nil {
                _ = try? await SupabaseService.client.auth.setSession(accessToken: at, refreshToken: rt)
            }
            ready = true
        }
    }
}

/// Screenshot-loop deep link for the full app shell (bottom nav + landing).
/// NUKE_DEBUG_SCREEN=app → injects the owner session, then shows MainTabView so the
/// loop sees the real tab bar (EXPLORE leftmost) + receipt-first landing. DEBUG only.
private struct DebugAppDeepLink: View {
    @State private var ready = false
    var body: some View {
        Group {
            if ready {
                MainTabView()
            } else {
                Color(.systemBackground).overlay { ProgressView() }
            }
        }
        .task {
            let env = ProcessInfo.processInfo.environment
            if let at = env["NUKE_DEBUG_ACCESS_TOKEN"], !at.isEmpty,
               let rt = env["NUKE_DEBUG_REFRESH_TOKEN"], !rt.isEmpty,
               SupabaseService.currentUserId == nil {
                _ = try? await SupabaseService.client.auth.setSession(accessToken: at, refreshToken: rt)
            }
            ready = true
        }
    }
}

/// Screenshot-loop deep link for the owner's PROFILE (the fleet headline + garage).
/// NUKE_DEBUG_SCREEN=profile → injects the owner session, then shows ProfileTab on
/// the owner so the maker's fleet worth/labor headline renders. DEBUG only.
private struct DebugProfileDeepLink: View {
    @State private var ready = false
    var body: some View {
        Group {
            if ready {
                ProfileTab(ownUserId: SupabaseService.currentUserId, onSignIn: nil)
            } else {
                Color(.systemBackground).overlay { ProgressView() }
            }
        }
        .task {
            let env = ProcessInfo.processInfo.environment
            if let at = env["NUKE_DEBUG_ACCESS_TOKEN"], !at.isEmpty,
               let rt = env["NUKE_DEBUG_REFRESH_TOKEN"], !rt.isEmpty,
               SupabaseService.currentUserId == nil {
                _ = try? await SupabaseService.client.auth.setSession(accessToken: at, refreshToken: rt)
            }
            ready = true
        }
    }
}

/// Screenshot-loop deep link for the garage cards.
/// NUKE_DEBUG_SCREEN=garage → injects the session (if given), then roots on the signed-in account's GarageView.
/// Signed out it says so instead of reading anything. DEBUG only.
private struct DebugGarageDeepLink: View {
    @State private var ready = false
    var body: some View {
        Group {
            if ready {
                if let userId = SupabaseService.currentUserId {
                    NavigationStack { GarageView(userId: userId) }
                } else {
                    ContentUnavailableView("Signed out", systemImage: "car.side",
                                           description: Text("The garage reads the signed-in account's vehicles."))
                }
            } else {
                Color(.systemBackground).overlay { ProgressView() }
            }
        }
        .task {
            let env = ProcessInfo.processInfo.environment
            if let at = env["NUKE_DEBUG_ACCESS_TOKEN"], !at.isEmpty,
               let rt = env["NUKE_DEBUG_REFRESH_TOKEN"], !rt.isEmpty,
               SupabaseService.currentUserId == nil {
                _ = try? await SupabaseService.client.auth.setSession(accessToken: at, refreshToken: rt)
            }
            ready = true
        }
    }
}

/// Screenshot-loop deep link for the live-pipeline / Today surface.
/// NUKE_DEBUG_SCREEN=today → roots the app on TodayView (authed) so the ENGINE
/// worklight (the live analysis stream) renders for the real owner. DEBUG only.
private struct DebugTodayDeepLink: View {
    @State private var ready = false
    var body: some View {
        Group {
            if ready {
                TodayView()
            } else {
                Color(.systemBackground).overlay { ProgressView() }
            }
        }
        .task {
            let env = ProcessInfo.processInfo.environment
            if let at = env["NUKE_DEBUG_ACCESS_TOKEN"], !at.isEmpty,
               let rt = env["NUKE_DEBUG_REFRESH_TOKEN"], !rt.isEmpty,
               SupabaseService.currentUserId == nil {
                _ = try? await SupabaseService.client.auth.setSession(accessToken: at, refreshToken: rt)
            }
            ready = true
        }
    }
}

/// Screenshot-loop deep link for the cohort terminal.
/// NUKE_DEBUG_COHORT="year|make|model" → roots the app on that cohort. DEBUG only.
private struct DebugCohortDeepLink: View {
    let spec: String
    private var parsed: (make: String, model: String, year: Int)? {
        let p = spec.split(separator: "|").map(String.init)
        guard p.count == 3, let yr = Int(p[0]) else { return nil }
        return (p[1], p[2], yr)
    }
    var body: some View {
        Group {
            if let c = parsed {
                if ProcessInfo.processInfo.environment["NUKE_DEBUG_PRODUCTION_ONLY"] == "1" {
                    DebugProductionDeepLink(make: c.make, model: c.model, year: c.year)
                } else {
                    NavigationStack {
                        CohortTerminalView(make: c.make, model: c.model, year: c.year)
                    }
                }
            } else {
                Color(.systemBackground)
            }
        }
    }
}
#endif

#if DEBUG
private extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}
#endif

#if DEBUG
/// NUKE_DEBUG_SITE=lat,lon,radiusMeters: one site for the photo-days screenshot loop, standing in for a site the
/// person confirmed at ignition. Absent → no site, so the screen shows photo days by time only. DEBUG only.
enum DebugPhotoDaysSite {
    static var sites: [Site] {
        guard let raw = ProcessInfo.processInfo.environment["NUKE_DEBUG_SITE"] else { return [] }
        let p = raw.split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
        guard p.count == 3 else { return [] }
        return [Site(name: "SITE 01", latitude: p[0], longitude: p[1], radiusMeters: p[2])]
    }
}
#endif
