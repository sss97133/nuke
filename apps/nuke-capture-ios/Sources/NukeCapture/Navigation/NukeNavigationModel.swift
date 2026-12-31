// NukeNavigationModel.swift — where the person is in the app, kept above the TabView.
//
// The root is a `.sidebarAdaptable` TabView (MainTabView): the bottom tab bar on an iPhone-shaped window,
// a sidebar where the window is wide (iPhone Duo unfolded, landscape on a large phone). Folding, unfolding,
// rotating or moving between displays rebuilds the scene's views; this model and the scene's stored
// destination are what keep the person's place through that.
//
import Observation
import SwiftUI

/// The market and the car search each have their own navigation stack.
/// A grant changes what is inside Photos, never the positions of someone's tabs.
enum NukeDestination: String, Hashable, CaseIterable {
    case market, cars, garage, photos, inbox

    var storageKey: String {
        switch self {
        case .market: "explore"
        case .cars: "cars"
        case .garage: "garage"
        case .photos: "library"
        case .inbox: "work"
        }
    }

    init?(storageKey: String) {
        switch storageKey {
        case "explore", "profile": self = .market
        case "library": self = .photos
        case "work": self = .inbox
        default: self.init(rawValue: storageKey)
        }
    }

    var title: String {
        switch self {
        case .market: "Market"
        case .cars: "Cars"
        case .garage: "Garage"
        case .photos: "Photos"
        case .inbox: "Inbox"
        }
    }

    var systemImage: String {
        switch self {
        case .market: "chart.xyaxis.line"
        case .cars: "magnifyingglass"
        case .garage: "car.2"
        case .photos: "photo.on.rectangle"
        case .inbox: "tray"
        }
    }

    static func sections(signedIn: Bool) -> [Self] {
        signedIn ? allCases : [.market, .cars]
    }
}

/// Keep the tapped field and its source when the window changes size. A hidden
/// tab can have a different field open, even on the very same vehicle.
@MainActor
@Observable
final class VehicleFieldHistory {
    var routes: [VehicleFieldRoute] = []
}

@MainActor
@Observable
final class NukeNavigationModel {
    var destination: NukeDestination = MainTabView.defaultTab
    let marketFields = VehicleFieldHistory()
    let carFields = VehicleFieldHistory()
    let garageFields = VehicleFieldHistory()
    let photoFields = VehicleFieldHistory()
    let inboxFields = VehicleFieldHistory()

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
    /// Preserve existing deep links for local capture and testing.
    static var debugDestination: NukeDestination? {
        let env = ProcessInfo.processInfo.environment
        if let requested = env["NUKE_DEBUG_DESTINATION"] { return NukeDestination(storageKey: requested) }
        switch env["NUKE_DEBUG_EXPLORE_MODE"] {
        case "map", "feed": return .cars
        case "pulse", "live", "market", "listings": return .market
        default: return nil
        }
    }
    #endif
}
