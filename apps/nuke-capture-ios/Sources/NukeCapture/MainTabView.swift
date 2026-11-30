// MainTabView.swift — the app's destinations, drawn by the system (sidebar-first, iPhone Duo phase 1).
//
// Every destination is a SwiftUI Tab in a `.sidebarAdaptable` TabView, so iOS places it for the hardware:
// the vertical side bar on iPhone Duo's outer display and inner landscape, the bottom tab bar on other
// iPhones, a sidebar on iPad. Nuke draws no navigation of its own (the old Explore segmented control is
// gone: custom bars never move to the side).
//
//   MARKET       Browse (auction lots + classified asks; "For sale" is its filter), Auctions (the live
//                board by clock), Map, Trends. The signed-out front door: a visitor lands on Browse.
//   YOURS        signed in: Garage (the account's vehicle records), Work (signatures, jobs, Capture when
//                the photo grant exists; badge = what needs you). Library (full Photos access) is a
//                sidebar row on wide screens and is reached from Garage on small ones.
//   CONTRIBUTING organizations with a live or stalling relation (contribution, never ownership);
//                sidebar rows on wide screens, the profile's Organizations list everywhere.
//   PROFILE      the owner's record (own when signed in, the sample in explore mode).
//   SEARCH       the universal-search door the web uses: cars, organizations, people.
//
// Where the person is lives in NukeNavigationModel, above the TabView, so a fold, rotation or resize
// keeps the destination, search, Browse filter, scroll place and open vehicle.

import Photos
import SwiftUI

struct MainTabView: View {
    @EnvironmentObject private var session: SessionStore
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("exploreMode") private var exploreMode = false
    @State private var photoGrant = Self.currentPhotoGrant()
    @State private var fullAccess = (Self.currentPhotoStatus() == .authorized)
    @State private var nav = NukeNavigationModel.launch()
    /// "<account scope>|<destination>": restores the place when the system rebuilds the scene (iPhone Duo
    /// moves the app between displays), never across accounts.
    @SceneStorage("nuke.destination") private var storedDestination = ""
    @State private var narrowTabBar = false
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @ObservedObject private var inboxBadge = InboxBadgeStore.shared
    /// Live per-photo progress for this shooting session (feeds the Live Activity).
    @StateObject private var ingest = CaptureIngestStore()
    @ObservedObject private var workRoute = WorkProgressRoute.shared

    private var accountScope: String {
        session.isSignedIn ? (SupabaseService.currentUserId ?? "signed-in") : "visitor"
    }

    var body: some View {
        TabView(selection: $nav.destination) {
            TabSection("Market") {
                Tab("Browse", systemImage: "square.stack", value: NukeDestination.browse) {
                    ExploreView(lens: nav.narrowTabBar ? nav.phoneLens : .browse)
                }
                // Room for a row per read: the side bar (Duo, iPad). A five-slot bar gets one Market tab.
                if !nav.narrowTabBar {
                    Tab("Auctions", systemImage: "timer", value: NukeDestination.auctions) {
                        ExploreView(lens: .auctions)
                    }
                    Tab("Map", systemImage: "map", value: NukeDestination.map) {
                        ExploreView(lens: .map)
                    }
                    Tab("Trends", systemImage: "square.grid.2x2", value: NukeDestination.trends) {
                        ExploreView(lens: .trends)
                    }
                }
            }

            // Vehicle records are a primary destination, independent of Photos access, ownership status
            // and whether any photos have been filed. Work: every signed-in account has it, so a client
            // without a photo grant still has a console; Capture inside stays gated on the grant.
            if session.isSignedIn, let userId = SupabaseService.currentUserId {
                TabSection("Yours") {
                    Tab("Garage", systemImage: "car.2", value: NukeDestination.garage) {
                        NavigationStack { GarageView(userId: userId) }
                    }
                    Tab("Work", systemImage: "wrench.and.screwdriver", value: NukeDestination.work) {
                        WorkConsoleView(showCapture: photoGrant)
                    }
                    .badge(inboxBadge.badge)
                    // LIBRARY — the owner's whole photo library at Photos speed. A sidebar row where there
                    // is room; on a five-slot bar Garage opens it (owner decision, 2026-11-30).
                    if fullAccess, !nav.narrowTabBar {
                        Tab("Library", systemImage: "photo.on.rectangle.angled", value: NukeDestination.library) {
                            LibraryView()
                        }
                        .defaultVisibility(.hidden, for: .tabBar)
                    }
                }
            }

            // A five-slot bar has no room for these rows: the profile's Organizations list reaches them.
            if session.isSignedIn, !nav.organizations.isEmpty, !nav.narrowTabBar {
                TabSection("Contributing") {
                    ForEach(nav.organizations) { org in
                        Tab(org.name, systemImage: "building.2", value: NukeDestination.org(org.id)) {
                            NavigationStack { OrganizationView(orgId: org.id, fallbackName: org.name) }
                        }
                        .defaultVisibility(.hidden, for: .tabBar)
                    }
                }
            }

            Tab("Profile", systemImage: "person", value: NukeDestination.profile) {
                profileTab
            }

            Tab(value: NukeDestination.search, role: .search) {
                ExploreView(lens: .search)
            }
        }
        .tabViewStyle(.sidebarAdaptable)
        // How much room the system's bar has: an iPhone-shaped window gets the five-slot bottom bar.
        // Measured on the whole window (ignoring safe areas, so the keyboard never flips the bar mode
        // and rebuilds the tabs under a search field mid-typing).
        // How much room the system's bar has: an iPhone-shaped window gets the five-slot bottom bar.
        // Read from the window scene when the size classes change (rotation, a fold, a move between
        // iPhone Duo's displays, an iPad resize), not from a view-geometry observer: one on the TabView
        // spun the keyboard's first-responder layout in a loop once a search field took focus.
        .onAppear { updateBarRoom() }
        .onChange(of: horizontalSizeClass) { _, _ in updateBarRoom() }
        .onChange(of: verticalSizeClass) { _, _ in updateBarRoom() }
        .environment(nav)
        // Photo work in motion shows as a Live Activity (Dynamic Island + Lock Screen), driven by
        // WorkLiveActivityController, not as a bar over the app. Only when the user has switched
        // Live Activities off does the in-app bar return, and then only while work is actually
        // moving (WorkLiveProgress.liveRows), never for rows that finished or stalled.
        .modifier(ConditionalTopInset(showBar: showsFallbackBar) {
            CaptureIngestBar(store: ingest)
        })
        // The Live Activity's tap opens the per-photo list here.
        .sheet(isPresented: $workRoute.showList) {
            CaptureIngestListSheet(store: ingest)
        }
        .task(id: accountScope) {
            guard session.isSignedIn, let uid = SupabaseService.currentUserId else {
                WorkLiveActivityController.shared.detach()
                return
            }
            #if DEBUG
            if FixtureBackend.isActive { return }   // UI tests run on a fake host; no Realtime there
            #endif
            WorkLiveActivityController.shared.attach(store: ingest)
            await ingest.run(userId: uid)
        }
        .task(id: accountScope) {
            guard session.isSignedIn, let uid = SupabaseService.currentUserId else { return }
            await nav.loadOrganizations(userId: uid)
        }
        // Discard another account's navigation and private screen state. Merely returning from a sheet,
        // another tab, a fold or a rotation must preserve the user's place.
        .id(accountScope)
        .onAppear { restoreDestination() }
        // A new account starts from a fresh place (its own default, search and filters).
        .onChange(of: accountScope) { _, _ in
            nav = NukeNavigationModel()
            nav.narrowTabBar = narrowTabBar
            restoreDestination()
        }
        .onChange(of: nav.destination) { _, d in storedDestination = accountScope + "|" + d.storageKey }
        .onChange(of: fullAccess) { _, _ in
            nav.destination = Self.availableTab(nav.destination, signedIn: session.isSignedIn, fullAccess: fullAccess)
        }
        .task(id: accountScope) { await inboxBadge.refresh() }
        .onChange(of: scenePhase) { _, phase in
            // Settings round-trips can change the grant — re-read it.
            if phase == .active {
                photoGrant = Self.currentPhotoGrant()
                fullAccess = (Self.currentPhotoStatus() == .authorized)
                Task { await inboxBadge.refresh() }
                Task { await ingest.refresh() }
            }
        }
    }

    private func updateBarRoom() {
        let narrow = NukeNavigationModel.isNarrowTabBar(SceneMetrics.windowSize,
                                                        phone: UIDevice.current.userInterfaceIdiom == .phone)
        // Write only on a real change: an @Observable write notifies even for the same value.
        if narrowTabBar != narrow { narrowTabBar = narrow }
        guard nav.narrowTabBar != narrow else { return }
        nav.narrowTabBar = narrow
        nav.fitDestination()
    }

    /// The scene's last place for this same account, when it is still a place this account can go.
    /// Anything else (first launch, another account, a gone grant) lands on the default.
    private func restoreDestination() {
        let parts = storedDestination.split(separator: "|", maxSplits: 1).map(String.init)
        guard parts.count == 2, parts[0] == accountScope, nav.destination == Self.defaultTab,
              let d = NukeDestination(storageKey: parts[1]) else { return }
        if case .org = d { return }   // organization rows arrive with their read; don't select one before it
        nav.destination = Self.availableTab(d, signedIn: session.isSignedIn, fullAccess: fullAccess)
        nav.fitDestination()
    }

    /// The in-app bar is only the fallback for a phone with Live Activities switched off, and only
    /// while photo work is live.
    private var showsFallbackBar: Bool {
        guard session.isSignedIn, !ingest.isHidden else { return false }
        guard !WorkLiveActivityController.shared.activitiesEnabled else { return false }
        return !WorkLiveProgress.liveRows(ingest.rows, now: Date()).isEmpty
    }

    /// The Garage destination exists only for a signed-in account; elsewhere the profile pushes the Garage screen.
    private var openGarageTab: (() -> Void)? {
        guard session.isSignedIn else { return nil }
        return { nav.destination = .garage }
    }

    private var profileTab: some View {
        // Explore mode passes nil → profile search + a Sign In door in the
        // ProfileTab toolbar (not-signing-in is never a dead end).
        ProfileTab(
            ownUserId: session.isSignedIn ? SupabaseService.currentUserId : nil,
            onSignIn: session.isSignedIn ? nil : { exploreMode = false }
        )
        // The profile's garage counts open the Garage tab, where the vehicles are listed.
        .environment(\.openGarageTab, openGarageTab)
    }

    /// Everyone lands on Browse: the populated world is the front door for a visitor, and for a signed-in
    /// owner it is the answer to "what is this app". Garage, Work and Profile are one tap away. The
    /// first-run photo scan (IgnitionView) runs BEFORE this view exists, so a new account still gets its
    /// intro and scan first and lands here when it finishes.
    static let defaultTab: NukeDestination = .browse

    static func availableTab(_ selected: NukeDestination, signedIn: Bool, fullAccess: Bool) -> NukeDestination {
        switch selected {
        case .library where !(signedIn && fullAccess): return signedIn ? .garage : .browse
        case .work, .garage, .library, .org: return signedIn ? selected : .browse
        default: return selected
        }
    }

    /// Photo grant exists = .authorized or .limited (matches SyncEngine).
    static func currentPhotoGrant() -> Bool {
        let status = currentPhotoStatus()
        return status == .authorized || status == .limited
    }

    /// Account and tabs describe the same PhotoKit status. Fixture overrides
    /// never request or modify the device's real permission and are DEBUG-only.
    static func currentPhotoStatus() -> PHAuthorizationStatus {
        #if DEBUG
        if FixtureBackend.isActive {
            switch ProcessInfo.processInfo.environment["NUKE_FIXTURE_PHOTOS_STATUS"] {
            case "full": return .authorized
            case "limited": return .limited
            case "off": return .denied
            case "restricted": return .restricted
            case "not-requested": return .notDetermined
            default: break
            }
        }
        #endif
        return PHPhotoLibrary.authorizationStatus(for: .readWrite)
    }
}

/// Conditionally applies safeAreaInset only when content should show.
/// Avoids reserving top space under the Dynamic Island when the bar is hidden.
private struct ConditionalTopInset<Bar: View>: ViewModifier {
    let showBar: Bool
    @ViewBuilder let bar: () -> Bar

    func body(content: Content) -> some View {
        if showBar {
            content.safeAreaInset(edge: .top, spacing: 0) { bar() }
        } else {
            content
        }
    }
}
