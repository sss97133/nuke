// Shelves.swift — which businesses have a catalogue the app can open: a shop's pieces, a restaurant's dishes.
// Place pages and magazine pages ask here before they offer one, so no button leads to an empty page.

import Foundation
import SwiftUI

@MainActor
@Observable
final class Shelves {
    static let shared = Shelves()

    /// One row of `v_island_shelf`: a catalogue, and the listed place it belongs to when there is one.
    private struct Row: Decodable { let shelf_org_id: String; let org_id: String? }
    private var shelves: [String: String] = [:]

    private init() {
        if let (data, _) = IslandCache.read("shelves"), let rows = try? JSONDecoder().decode([Row].self, from: data) { keep(rows) }
    }

    /// The id `BoutiqueSheet` opens for a business. Nil when it has no catalogue, or the list was never read.
    func shelf(_ org: String?) -> String? { org.flatMap { shelves[$0.lowercased()] } }

    func refresh() async {
        do {
            let data = try await IslandREST.get("v_island_shelf", query: [.init(name: "select", value: "shelf_org_id,org_id")])
            let rows = try JSONDecoder().decode([Row].self, from: data)
            guard !rows.isEmpty else { return }
            IslandCache.write("shelves", data)
            keep(rows)
        } catch { Diagnostics.degraded("shelves", subject: "v_island_shelf", error) }
    }

    private func keep(_ rows: [Row]) {
        var known: [String: String] = [:]
        for row in rows {
            known[row.shelf_org_id.lowercased()] = row.shelf_org_id
            if let place = row.org_id?.lowercased(), known[place] == nil { known[place] = row.shelf_org_id }
        }
        if known != shelves { shelves = known }
    }
}
