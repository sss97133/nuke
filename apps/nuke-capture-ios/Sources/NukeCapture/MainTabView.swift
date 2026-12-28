// System tabs preserve a separate path per question. Only the two public roots exist before sign-in.
// The account sheet and private roots are scoped to one account. Photos access is checked inside its tab.

import Photos
import SwiftUI

struct MainTabView: View {
    @EnvironmentObject private var session: SessionStore
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("exploreMode") private var exploreMode = false
    @State private var photoGrant = Self.currentPhotoGrant()
    @State private var fullAccess = (Self.currentPhotoStatus() == .authorized)
    @State private var nav = NukeNavigationModel()
    @State private var showingProfile = false
    /// "<account scope>|<destination>": restores the place when the system rebuilds the scene (a fold, an
    /// unfold, a move between displays), never across accounts.
    @SceneStorage("nuke.destination") private var storedDestination = ""
    @ObservedObject private var inboxBadge = InboxBadgeStore.shared
    /// Live per-photo progress for this shooting session (feeds the Live Activity).
    @StateObject private var ingest = CaptureIngestStore()
    @State private var openReads = OpenReads()
    @ObservedObject private var workRoute = WorkProgressRoute.shared

    private var accountScope: String {
        session.isSignedIn ? (SupabaseService.currentUserId ?? "signed-in") : "visitor"
    }

    var body: some View {
        TabView(selection: $nav.destination) {
            Tab(NukeDestination.market.title, systemImage: NukeDestination.market.systemImage, value: NukeDestination.market) {
                MarketHomeView(visible: nav.destination == .market && !showingProfile && !workRoute.showList,
                               profile: { showingProfile = true })
                    .environment(nav.marketFields)
            }
            Tab(NukeDestination.cars.title, systemImage: NukeDestination.cars.systemImage, value: NukeDestination.cars) {
                ExploreView()
                    .environment(nav.carFields)
            }
            if session.isSignedIn {
                Tab(NukeDestination.garage.title, systemImage: NukeDestination.garage.systemImage, value: NukeDestination.garage) {
                    NavigationStack {
                        if let userId = SupabaseService.currentUserId {
                            GarageView(userId: userId, profile: { showingProfile = true }).hostsVehicleFieldPages()
                                .environment(nav.garageFields)
                        } else {
                            ProgressView("Opening Garage…")
                        }
                    }
                }
                Tab(NukeDestination.photos.title, systemImage: NukeDestination.photos.systemImage, value: NukeDestination.photos) {
                    PhotoHomeView(fullAccess: fullAccess, hasAccess: photoGrant)
                        .id(fullAccess)
                        .environment(nav.photoFields)
                }
                Tab(NukeDestination.inbox.title, systemImage: NukeDestination.inbox.systemImage, value: NukeDestination.inbox) {
                    InboxView()
                        .environment(nav.inboxFields)
                }
                .badge(inboxBadge.badge)
            }
        }
        // The system draws the sections: a tab bar where the window is iPhone-shaped, a sidebar where it
        // is wide. A fold or unfold only changes which; the selection above survives it.
        .tabViewStyle(.sidebarAdaptable)
        .sheet(isPresented: $showingProfile) { profileTab }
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
            // Resume this account's previously scanned pages even if the scanner stays closed.
            PaperworkQueue.shared.kick()
            WorkLiveActivityController.shared.attach(store: ingest)
            await ingest.run(userId: uid)
        }
        // Discard another account's navigation and private screen state. Merely
        // returning from a sheet or another tab must preserve the user's place.
        .id(accountScope)
        // A new account starts from its own place: the scene's stored section when it was this account's,
        // else the default. Another account's open vehicle pages are dropped with the old model.
        .onChange(of: accountScope, initial: true) { old, new in
            if old != new { showingProfile = false; nav = NukeNavigationModel() }
            nav.destination = Self.launchDestination(stored: storedDestination, accountScope: new,
                                                     signedIn: session.isSignedIn, fullAccess: fullAccess)
        }
        .onChange(of: nav.destination) { _, d in
            storedDestination = NukeNavigationModel.stored(d, accountScope: accountScope)
        }
        .onChange(of: fullAccess) { _, _ in
            nav.destination = Self.availableTab(nav.destination, signedIn: session.isSignedIn, fullAccess: fullAccess)
        }
        .task(id: accountScope) {
            openReads.started()
            await inboxBadge.refresh()
            // The Home Screen reactor follows the account's activity (ReactorIcon.swift).
            await ReactorIcon.refresh(signedIn: session.isSignedIn)
        }
        .onReceive(NotificationCenter.default.publisher(for: .photoAccessAnswered)) { _ in
            // Photo days closed: the grant re-read it held back (or that never ran, the app never having left).
            rereadPhotoGrant()
        }
        .onChange(of: scenePhase) { _, phase in
            let returned = openReads.shouldRead(on: phase)
            // Settings round-trips can change the grant — re-read it.
            if phase == .active {
                // Keep the access screen stable until the person leaves it.
                if !PhotoDaysPresence.isUp { rereadPhotoGrant() }
                guard returned else { return }   // this screen's own reads are already on their way
                Task { await inboxBadge.refresh() }
                Task { await ingest.refresh() }
                Task { await ReactorIcon.refresh(signedIn: session.isSignedIn) }
            }
        }
    }

    private func rereadPhotoGrant() {
        photoGrant = Self.currentPhotoGrant()
        fullAccess = (Self.currentPhotoStatus() == .authorized)
        if fullAccess { LibraryStore.shared.readIfAllowed() }  // access given while we were away or on Photo days
    }

    /// The in-app bar is only the fallback for a phone with Live Activities switched off, and only
    /// while photo work is live.
    private var showsFallbackBar: Bool {
        guard session.isSignedIn, !ingest.isHidden else { return false }
        guard !WorkLiveActivityController.shared.activitiesEnabled else { return false }
        return !WorkLiveProgress.liveRows(ingest.rows, now: Date()).isEmpty
    }

    /// The Garage tab exists only for a signed-in account; elsewhere the profile pushes the Garage screen.
    private var openGarageTab: (() -> Void)? {
        guard session.isSignedIn else { return nil }
        return { showingProfile = false; nav.destination = .garage }
    }

    private var profileTab: some View {
        // Explore mode passes nil → profile search + a Sign In door in the
        // ProfileTab toolbar (not-signing-in is never a dead end).
        ProfileTab(
            ownUserId: session.isSignedIn ? SupabaseService.currentUserId : nil,
            onSignIn: session.isSignedIn ? nil : { showingProfile = false; exploreMode = false },
            close: { showingProfile = false }
        )
        // The profile's garage counts open the Garage tab, where the vehicles are listed.
        .environment(\.openGarageTab, openGarageTab)
    }

    nonisolated static let defaultTab: NukeDestination = .market

    /// Where a scene opens: a DEBUG launch override, else the scene's stored place for this same account
    /// (when the account can still go there), else the default.
    static func launchDestination(stored: String, accountScope: String, signedIn: Bool, fullAccess: Bool) -> NukeDestination {
        #if DEBUG
        if let d = NukeNavigationModel.debugDestination {
            return availableTab(d, signedIn: signedIn, fullAccess: fullAccess)
        }
        #endif
        return NukeNavigationModel.restored(stored, accountScope: accountScope, signedIn: signedIn,
                                            fullAccess: fullAccess) ?? defaultTab
    }

    static func availableTab(_ selected: NukeDestination, signedIn: Bool, fullAccess: Bool) -> NukeDestination {
        NukeDestination.sections(signedIn: signedIn).contains(selected) ? selected : defaultTab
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

/// A top bar that takes space only while it shows. The inset itself is always there: adding and removing it rebuilt the
/// tabs underneath, and the open screen sent all its reads again.
struct ConditionalTopInset<Bar: View>: ViewModifier {
    let showBar: Bool
    @ViewBuilder let bar: () -> Bar

    func body(content: Content) -> some View {
        content.safeAreaInset(edge: .top, spacing: 0) {
            if showBar { bar() }
        }
    }
}
