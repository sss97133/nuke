// Shelves.swift — which businesses have a catalogue the app can open: a shop's pieces, a restaurant's dishes.
// Place pages and magazine pages ask here before they offer one, so no button leads to an empty page.

import Foundation
import SwiftUI

@MainActor
@Observable
final class Shelves {
    static let shared = Shelves()

    /// What a business offers, and how old the reading is.
    struct Catalogue: Hashable {
        /// The id `BoutiqueSheet` opens.
        let id: String
        let isMenu: Bool
        let pieces: Int?
        /// "July 2026", or "2024" when it was read from a printed guide.
        let asOf: String?
        /// A menu's own order: starters before desserts, food before drinks. Empty when the reading didn't keep it.
        let sections: [String]
        /// Pictures of its own pieces, the best first.
        let photos: [URL]
        /// Sold on the brand's own site, and in no shop here that we know of.
        let elsewhere: Bool
    }

    /// One row of `v_island_shelf`: a catalogue, and the listed place it belongs to when there is one.
    private struct Row: Decodable {
        let shelf_org_id: String
        let org_id: String?
        let offers: String?
        let pieces: Int?
        let as_of: String?
        let sections: [String]?
        let photos: [String]?
        let sold: String?
        var catalogue: Catalogue {
            .init(id: shelf_org_id, isMenu: offers == "menu", pieces: pieces, asOf: Shelves.month(as_of), sections: sections ?? [],
                  photos: (photos ?? []).compactMap(URL.init(string:)), elsewhere: sold == "elsewhere")
        }
    }
    private var shelves: [String: Catalogue] = [:]
    struct Brand: Hashable { let name: String; let shelf: Catalogue }
    /// Brands that sell on their own site and have no listed place here, the fullest first.
    private(set) var brands: [Brand] = []

    private init() {
        if let (data, _) = IslandCache.read("shelves"), let rows = try? JSONDecoder().decode([Row].self, from: data) { keep(rows) }
    }

    /// A business's catalogue. Nil when it has none, or the list was never read.
    func shelf(_ org: String?) -> Catalogue? { org.flatMap { shelves[$0.lowercased()] } }

    /// "2026-07" reads "July 2026" and "2024" stays a year.
    nonisolated static func month(_ text: String?) -> String? {
        guard let parts = text?.split(separator: "-").map({ Int($0) }), let year = parts.first ?? nil else { return nil }
        guard parts.count > 1, let month = parts[1], (1...12).contains(month) else { return String(year) }
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "en_GB")
        return calendar.standaloneMonthSymbols[month - 1] + " " + String(year)
    }

    func refresh() async {
        do {
            let data = try await IslandREST.get("v_island_shelf", query: [.init(name: "select", value: "*")])
            let rows = try JSONDecoder().decode([Row].self, from: data)
            guard !rows.isEmpty else { return }
            IslandCache.write("shelves", data)
            keep(rows)
            struct Named: Decodable { let org_id, business_name: String }
            let placeless = rows.filter { $0.org_id == nil && $0.sold == "elsewhere" }
            let names = try await IslandREST.rpc("mag_shop_directory", [String: String](), as: Named.self)
            let named = Dictionary(names.map { ($0.org_id.lowercased(), $0.business_name) }, uniquingKeysWith: { a, _ in a })
            brands = placeless.compactMap { row in named[row.shelf_org_id.lowercased()].map { Brand(name: $0, shelf: row.catalogue) } }
                .sorted { ($0.shelf.pieces ?? 0) > ($1.shelf.pieces ?? 0) }
        } catch { Diagnostics.degraded("shelves", subject: "v_island_shelf", error) }
    }

    private func keep(_ rows: [Row]) {
        var known: [String: Catalogue] = [:]
        for row in rows { known[row.shelf_org_id.lowercased()] = row.catalogue }
        for row in rows { if let place = row.org_id?.lowercased(), known[place] == nil { known[place] = row.catalogue } }
        if known != shelves { shelves = known }
    }
}

extension IslandPlace {
    /// What a list and its page show of it: its own photograph, else a shop's own pieces.
    @MainActor var shown: [URL] {
        if let face { return [face] }
        guard kind == IslandKind.shop.rawValue, let shelf = Shelves.shared.shelf(org_id), !shelf.isMenu else { return [] }
        return shelf.photos
    }
}
