// NukeNavigationModel.swift — where the person is in the app, kept above the TabView.
//
// The root is a `.sidebarAdaptable` TabView (MainTabView): the bottom tab bar on an iPhone-shaped window,
// a sidebar where the window is wide (iPhone Duo unfolded, landscape on a large phone). Folding, unfolding,
// rotating or moving between displays rebuilds the scene's views; this model and the scene's stored
// destination are what keep the person's place through that.
//
// Restores the Duo phase 1 root (#4154) and the phase 2 field trail (#4159) on main. Five sections only,
// the ones main has: Library, Garage, Explore, Profile, Work.

import Observation
import SwiftUI

/// One root section. `storageKey` is what @SceneStorage keeps; it never changes once shipped.
enum NukeDestination: String, Hashable, CaseIterable {
    case library, garage, explore, profile, work

    var storageKey: String { rawValue }

    init?(storageKey: String) { self.init(rawValue: storageKey) }

    var title: String {
        switch self {
        case .library: "Library"
        case .garage: "Garage"
        case .explore: "Explore"
        case .profile: "Profile"
        case .work: "Work"
        }
    }

    var systemImage: String {
        switch self {
        case .library: "photo.on.rectangle.angled"
        case .garage: "car.2"
        case .explore: "magnifyingglass"
        case .profile: "person"
        case .work: "wrench.and.screwdriver"
        }
    }
}

@MainActor
@Observable
final class NukeNavigationModel {
    var destination: NukeDestination = MainTabView.defaultTab
    /// The open vehicle's field pages, root first (the card's tapped field, then what was opened from it).
    /// Kept here so a fold or unfold keeps them: wide, they fill the data pane beside the card; compact,
    /// they are pushed pages with the edge swipe back. Routes carry their vehicle id; another car ignores them.
    var vehicleFieldTrail: [VehicleFieldRoute] = []

    init(destination: NukeDestination = MainTabView.defaultTab) {
        self.destination = destination
    }

    /// The scene's stored place ("<account scope>|<storageKey>"), when it belongs to this account and is
    /// still a place this account can go. Anything else lands on the default.
    static func restored(_ stored: String, accountScope: String, signedIn: Bool, fullAccess: Bool) -> NukeDestination? {
        let parts = stored.split(separator: "|", maxSplits: 1).map(String.init)
        guard parts.count == 2, parts[0] == accountScope, let d = NukeDestination(storageKey: parts[1]) else { return nil }
        return MainTabView.availableTab(d, signedIn: signedIn, fullAccess: fullAccess)
    }

    static func stored(_ destination: NukeDestination, accountScope: String) -> String {
        accountScope + "|" + destination.storageKey
    }

    #if DEBUG
    /// Screenshot and UI-test entry: NUKE_DEBUG_DESTINATION=<library|garage|explore|profile|work>.
    static var debugDestination: NukeDestination? {
        ProcessInfo.processInfo.environment["NUKE_DEBUG_DESTINATION"].flatMap(NukeDestination.init(storageKey:))
    }
    #endif
}
