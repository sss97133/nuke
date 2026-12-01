// NukeNavigationModel.swift — where the app is, owned once, above every container.
//
// Sidebar-first navigation (iPhone Duo phase 1). Every destination is a system Tab, so iOS draws it:
// a vertical side bar on iPhone Duo's outer display and inner landscape, the bottom tab bar on other
// iPhones, a sidebar on iPad. Because the system rebuilds bars and columns as the device folds, rotates
// or resizes, nothing that says where the person is may live inside those containers. It lives here:
// the selected destination, each search field, Browse's filter, its scroll anchor and the vehicle it has
// open. MainTabView owns one model per account scope (its `.id(accountScope)` discards another account's
// place); a fold, a rotation or a size class change never does.

import Observation
import SwiftUI

/// Every place the side bar, tab bar or sidebar can take the person.
enum NukeDestination: Hashable {
    // Market
    case browse, auctions, map, trends
    // Yours (signed in)
    case garage, work, library
    // Contributing: an organization the account keeps a live or stalling relation with.
    case org(String)
    case profile, search

    /// A stable string for @SceneStorage, so a scene the system rebuilds (moving between iPhone Duo's
    /// displays) comes back where it was.
    var storageKey: String {
        switch self {
        case .browse: return "browse"
        case .auctions: return "auctions"
        case .map: return "map"
        case .trends: return "trends"
        case .garage: return "garage"
        case .work: return "work"
        case .library: return "library"
        case .org(let id): return "org:" + id
        case .profile: return "profile"
        case .search: return "search"
        }
    }

    init?(storageKey: String) {
        switch storageKey {
        case "browse": self = .browse
        case "auctions": self = .auctions
        case "map": self = .map
        case "trends": self = .trends
        case "garage": self = .garage
        case "work": self = .work
        case "library": self = .library
        case "profile": self = .profile
        case "search": self = .search
        default:
            guard storageKey.hasPrefix("org:") else { return nil }
            let id = String(storageKey.dropFirst(4))
            guard !id.isEmpty else { return nil }
            self = .org(id)
        }
    }
}

/// Browse shows auction lots and classified asks in one feed. "For sale" is a filter on it, not a second
/// list of the same cards (owner decision, 2026-11-30: serve each record once).
enum BrowseKind: String, CaseIterable, Identifiable {
    case all, auctions, forSale
    var id: String { rawValue }
    var title: String {
        switch self {
        case .all: return "Everything"
        case .auctions: return "Auctions"
        case .forSale: return "For sale"
        }
    }
    var systemImage: String {
        switch self {
        case .all: return "square.stack"
        case .auctions: return "timer"
        case .forSale: return "tag"
        }
    }
    func admits(_ item: ExploreFeedItem) -> Bool {
        switch self {
        case .all: return true
        case .auctions: return item.kind == .live
        case .forSale: return item.kind == .classified
        }
    }
}

/// An organization with a side bar row: live or stalling relations only (owner decision, 2026-11-30).
/// A relation is contribution, never ownership; the row says Contributing, and the organization's own
/// page shows the weight.
struct ActiveOrganization: Identifiable, Hashable {
    let id: String
    let name: String
}

@MainActor
@Observable
final class NukeNavigationModel {
    var destination: NukeDestination
    /// The Search tab's field (the universal-search door: cars, organizations, people).
    var searchQuery: String
    /// The Map's own field: a ZIP code or a car, kept with the map it drives.
    var mapQuery = ""
    var browseKind: BrowseKind = .all
    /// The Browse card at the top of the screen, so a rotation, fold or resize keeps the place.
    var browseAnchor: String?
    /// The vehicle Browse has open, kept here so a rebuilt column reopens it instead of dropping it.
    var browseVehicle: VehicleHeaderRow?
    /// The open vehicle's field pages, root first (the card's tapped field, then what was opened from it).
    /// Kept here so a fold or unfold keeps them: unfolded they fill the data pane beside the card, folded
    /// they are pushed pages with the edge swipe back. Routes carry their vehicle id; another car ignores them.
    var vehicleFieldTrail: [VehicleFieldRoute] = []
    var organizations: [ActiveOrganization] = []
    /// True where the system draws a five-slot horizontal tab bar (an iPhone-shaped window). There the
    /// Market keeps one tab and Browse's title menu switches Browse, Auctions, Map and Trends, so Garage,
    /// Work, Profile and Search stay one tap away instead of falling into "More". The iPhone Duo outer
    /// display, its inner screen and iPad have room, so each lens keeps its own side-bar row.
    var narrowTabBar = false
    /// The lens the single Market tab shows when `narrowTabBar` is on.
    var phoneLens: MarketLens = .browse

    /// Phone-shaped windows (long side much longer than the short side) on an iPhone idiom.
    static func isNarrowTabBar(_ size: CGSize, phone: Bool) -> Bool {
        guard phone, size.width > 0, size.height > 0 else { return false }
        return max(size.width, size.height) / min(size.width, size.height) > 1.75
    }

    /// Keep the same market read across a change in bar room: a lens tab folds into Market's title menu
    /// on a narrow bar, and comes back out as its own row when the side bar returns.
    func fitDestination() {
        if narrowTabBar {
            switch destination {
            case .auctions: phoneLens = .auctions; destination = .browse
            case .map: phoneLens = .map; destination = .browse
            case .trends: phoneLens = .trends; destination = .browse
            case .library: destination = .garage      // Garage opens the library on a narrow bar
            case .org: destination = .profile          // the profile lists the organizations
            default: break
            }
        } else if destination == .browse, phoneLens != .browse {
            switch phoneLens {
            case .auctions: destination = .auctions
            case .map: destination = .map
            case .trends: destination = .trends
            default: break
            }
            phoneLens = .browse
        }
    }

    init(destination: NukeDestination = .browse, searchQuery: String = "") {
        self.destination = destination
        self.searchQuery = searchQuery
    }

    /// The launch place. A DEBUG screenshot query lands on Search, where the query now lives.
    static func launch() -> NukeNavigationModel {
        #if DEBUG
        // Screenshot runs: start on any destination ("garage", "work", "map", …; storageKey form).
        if let key = ProcessInfo.processInfo.environment["NUKE_DEBUG_DESTINATION"],
           let d = NukeDestination(storageKey: key) {
            return NukeNavigationModel(destination: d)
        }
        if let q = ProcessInfo.processInfo.environment["NUKE_DEBUG_EXPLORE_QUERY"], !q.isEmpty {
            return NukeNavigationModel(destination: .search, searchQuery: q)
        }
        switch ProcessInfo.processInfo.environment["NUKE_DEBUG_EXPLORE_MODE"] {
        case "pulse": return NukeNavigationModel(destination: .trends)
        case "live": return NukeNavigationModel(destination: .auctions)
        case "map": return NukeNavigationModel(destination: .map)
        case "listings":
            let model = NukeNavigationModel(destination: .browse)
            model.browseKind = .forSale
            return model
        default: break
        }
        #endif
        return NukeNavigationModel()
    }

    /// Live and stalling relations, one row per organization, warmest first (the server's order).
    /// Dormant relations get no row; they stay listed on the profile.
    func loadOrganizations(userId: String) async {
        #if DEBUG
        if FixtureBackend.isActive { return }
        #endif
        do {
            let rows = try await OrgAffiliationsSection.loadAll(userId: userId)
            var seen = Set<String>()
            organizations = rows.compactMap { row in
                guard row.relation.state == "live" || row.relation.state == "stalling" else { return nil }
                let id = row.organization_id.lowercased()
                guard seen.insert(id).inserted else { return nil }
                return ActiveOrganization(id: id, name: row.name ?? "Organization")
            }
        } catch {
            // A failed read keeps the rows already shown; the profile still lists the relations.
            NSLog("NukeCapture organizations read failed: %@", String(describing: error))
        }
        if case .org(let id) = destination, !organizations.contains(where: { $0.id == id }) {
            destination = .profile
        }
    }
}

/// Size the work from the scene the app is in, never `UIScreen.main`: on iPhone Duo the window changes
/// size whenever the device folds or opens, and it doesn't always match a screen.
@MainActor
enum SceneMetrics {
    private static var scene: UIWindowScene? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
    }

    static var displayScale: CGFloat {
        let s = scene?.traitCollection.displayScale ?? UITraitCollection.current.displayScale
        return s > 0 ? s : 3
    }

    /// The app's current window size, in points (.zero before a scene exists).
    static var windowSize: CGSize {
        scene?.effectiveGeometry.coordinateSpace.bounds.size ?? .zero
    }

    /// The longer side of the app's current window, in points.
    static var longestWindowSide: CGFloat {
        guard let bounds = scene?.effectiveGeometry.coordinateSpace.bounds, bounds.width > 0 else { return 1024 }
        return max(bounds.width, bounds.height)
    }
}
