// Brand.swift — the one switch for the magazine-linked surfaces.
//
// The island app (hub, map, feed, villa pages, Requests, header) is brand-neutral and depends on
// none of the gated files. Gated while off (2026-12-10), kept on disk until the owner decides:
//   MagazineService, MagazineShelfView, ReaderView, ZoomableSpread, LoupeView, FaceStrip,
//   Boutique, Closet, AnalystDock, NavSheets, IslandMapView, ConciergeAgent, ConciergeService,
//   Inquiry, Theme's magazine copy. The hub's only door to them is the Reading room mark.
import Foundation

enum Brand {
    /// Off: no reading room, magazine shelf, boutique or closet, and no magazine copy.
    static let magazineEnabled = false
}

/// The device identity requests are keyed on. Same storage key as before, so existing
/// requests stay attached to this phone.
enum DeviceID {
    static var value: String {
        let key = "lofficiel.concierge.clientId"
        if let existing = UserDefaults.standard.string(forKey: key) { return existing }
        let id = UUID().uuidString
        UserDefaults.standard.set(id, forKey: key)
        return id
    }
}
