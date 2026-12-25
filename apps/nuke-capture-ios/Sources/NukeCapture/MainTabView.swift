// MainTabView.swift — LIBRARY · GARAGE · EXPLORE · PROFILE · WORK.
//
// Every section is a SwiftUI Tab in a `.sidebarAdaptable` TabView, so the system places it for the window:
// the bottom tab bar on an iPhone-shaped window, a sidebar where the window is wide (iPhone Duo unfolded,
// a regular-width window). Nuke draws no navigation chrome of its own. The selection lives in
// NukeNavigationModel and the scene's @SceneStorage, so a fold, rotation or display move keeps the place
// (Duo phase 1, #4154, restored on main).
//
// LIBRARY is the FOUNDATION for a signed-in owner with full access — their whole
// photo library at Photos speed (the source); everything else rides on top as
// glasses. Garage is the direct route to the account's vehicle profiles, with
// no Photos grant required. Library is shown only with full Photos access.
//
//   GARAGE   the signed-in account's vehicle records, searchable by year, make
//            or model. A row opens the full profile, including zero-photo records.
//   EXPLORE  the signed-out front door. The populated world of vehicles + the
//            cohort market terminal — reachable signed-out, no wall. An anon
//            visitor lands here; "not signing in" is never a dead end (Sign In
//            lives in the Profile toolbar). It remains the leftmost destination
//            for a visitor; the owner's Library and Garage precede it. Explore
//            is also the first tab selected after sign-in.
//   PROFILE  the owner's record (own when signed in, the sample in explore
//            mode); other profiles via handle search.
//   WORK     every signed-in account: signature queue, jobs in motion (each
//            opens JobView), open requirements. Its Capture section (the
//            capture gauge + pause toggle, the consent surface, and the
//            live-analysis worklight) shows only when the photo grant exists,
//            conditional BY DESIGN as the old Engine tab was.
//
// MAP stays cut from 1.0 — it returns in Build 2 as the pulse map
// (BUILD_2_SCOPE.md §5); Explore is its 1.0 stand-in. Recover MapTab from git
// when Build 2 needs it.

import Photos
import SwiftUI

struct MainTabView: View {
    @EnvironmentObject private var session: SessionStore
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("exploreMode") private var exploreMode = false
    @State private var photoGrant = Self.currentPhotoGrant()
    @State private var fullAccess = (Self.currentPhotoStatus() == .authorized)
    @State private var nav = NukeNavigationModel()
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
            // LIBRARY — the FOUNDATION (home for owners): the whole on-device
            // photo library at Photos speed (LibraryView). Maximum visibility to
            // the source; the DB rides on top as async glasses.
            if session.isSignedIn && fullAccess {
                Tab(NukeDestination.library.title, systemImage: NukeDestination.library.systemImage,
                    value: NukeDestination.library) {
                    LibraryView().onAppear { LibraryStore.shared.readIfAllowed() }
                }
            }

            // Vehicle records are a primary destination, independent of Photos
            // access, ownership status and whether any photos have been filed.
            if session.isSignedIn, let userId = SupabaseService.currentUserId {
                Tab(NukeDestination.garage.title, systemImage: NukeDestination.garage.systemImage,
                    value: NukeDestination.garage) {
                    NavigationStack { GarageView(userId: userId).hostsVehicleFieldPages() }
                }
            }

            // EXPLORE — the FRONT DOOR for anon visitors: the populated world +
            // the cohort market terminal. The anon spine reads explore-first.
            Tab(NukeDestination.explore.title, systemImage: NukeDestination.explore.systemImage,
                value: NukeDestination.explore) {
                ExploreView()
            }

            Tab(NukeDestination.profile.title, systemImage: NukeDestination.profile.systemImage,
                value: NukeDestination.profile) {
                profileTab
            }

            // WORK (was "Engine", before that "Today") — what needs you now: signatures,
            // jobs in motion, open requirements. Every signed-in account has it, so a
            // client without a photo grant still has a console. The Engine's capture
            // sections live inside as "Capture", still gated on the photo grant.
            if session.isSignedIn {
                Tab(NukeDestination.work.title, systemImage: NukeDestination.work.systemImage,
                    value: NukeDestination.work) {
                    WorkConsoleView(showCapture: photoGrant)
                }
                .badge(inboxBadge.badge)
            }
        }
        // The system draws the sections: a tab bar where the window is iPhone-shaped, a sidebar where it
        // is wide. A fold or unfold only changes which; the selection above survives it.
        .tabViewStyle(.sidebarAdaptable)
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
        // Discard another account's navigation and private screen state. Merely
        // returning from a sheet or another tab must preserve the user's place.
        .id(accountScope)
        // A new account starts from its own place: the scene's stored section when it was this account's,
        // else the default. Another account's open vehicle pages are dropped with the old model.
        .onChange(of: accountScope, initial: true) { old, new in
            if old != new { nav = NukeNavigationModel() }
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
                // Not under Photo days: a new grant inserts the Library tab, and on iOS 26 that rebuild loads the Work
                // tab's readers behind the open screen. Photo days asks for the re-read as it closes.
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

    /// Everyone lands on Explore: the populated world is the front door for a visitor, and for a
    /// signed-in owner it is the answer to "what is this app". Library, Garage, Profile and Work
    /// are one tap away. The first-run photo scan (IgnitionView) runs BEFORE this view exists,
    /// so a new account still gets its intro and scan first and lands here when it finishes.
    static let defaultTab: NukeDestination = .explore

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
        if selected == .library && !(signedIn && fullAccess) { return signedIn ? .profile : .explore }
        if selected == .work && !signedIn { return .explore }
        if selected == .garage && !signedIn { return .explore }
        return selected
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
