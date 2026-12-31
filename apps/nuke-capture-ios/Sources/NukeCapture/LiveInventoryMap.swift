// LiveInventoryMap.swift — the open board as the web Market tab draws it (#1043).
//
// nuke_frontend/src/pages/market/MarketInventoryMap.tsx and inventoryMap.ts: brands are boxes sized
// by their open lots; inside a brand box its decades are cells, each keeping its area down to the
// smallest, so a brand reads as a distribution (one decade dominating, a long tail). Boxes too small
// to identify keep their area as cells inside one combined box instead of vanishing into a count.
// The map and the list beneath it are one population: the open lots LiveBoardView holds
// (Bring a Trailer's board and the other houses'), never a read of its own. Tap a brand to narrow the list to it; tap a decade to narrow further.

import SwiftUI

enum LiveInventory {
    static func make(_ a: LiveAuction) -> String {
        let m = (a.make ?? "").trimmingCharacters(in: .whitespaces)
        return m.isEmpty ? "Make unrecorded" : m.uppercased()
    }

    /// "1970–1979", or "Year unrecorded" (the web's mapValue for era).
    static func decade(_ a: LiveAuction) -> String {
        guard let y = a.year, y > 0, y <= 9999 else { return "Year unrecorded" }
        let d = (y / 10) * 10
        return "\(d)–\(d + 9)"
    }

    struct Group: Identifiable {
        let key: String
        let lots: [LiveAuction]
        var id: String { key }
        var count: Int { lots.count }
    }

    static func groups(_ lots: [LiveAuction], by keyOf: (LiveAuction) -> String) -> [Group] {
        var order: [String] = []
        var map: [String: [LiveAuction]] = [:]
        for lot in lots {
            let k = keyOf(lot)
            if map[k] == nil { order.append(k) }
            map[k, default: []].append(lot)
        }
        let built: [Group] = order.map { Group(key: $0, lots: map[$0] ?? []) }
        return built.sorted { a, b in
            if a.count != b.count { return a.count > b.count }
            return a.key < b.key
        }
    }
}

/// The map: brand groups (Liquid Glass) with their decades inside, drawn by the one treemap
/// (GlassTreemap.swift). Makes too small to read fold into one cell that opens in place.
struct LiveInventoryMapView: View {
    let lots: [LiveAuction]
    var onSelect: (_ make: String?, _ decade: String?) -> Void = { _, _ in }

    private var groups: [TreemapDatum] {
        LiveInventory.groups(lots, by: LiveInventory.make).map { g in
            let shown = g.lots.lazy.compactMap { $0.make?.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty } ?? g.key
            return TreemapDatum(
                id: "lm:\(g.key)", label: shown, value: Double(g.count),
                children: LiveInventory.groups(g.lots, by: LiveInventory.decade).map { d in
                    TreemapDatum(id: "ld:\(g.key)|\(d.key)", label: d.key, value: Double(d.count))
                },
                wordmark: g.key == "Make unrecorded" ? nil : shown)
        }
    }

    var body: some View {
        GlassTreemapView(
            nodes: groups,
            scope: TreemapDatum(id: "live", label: "Open lots", value: Double(lots.count)),
            root: true,
            unit: { "\(Int($0.rounded()).formatted()) lots" },
            countNoun: "lots",
            valueTitle: "Open lots"
        ) { d, _ in
            if d.id.hasPrefix("lm:") {
                onSelect(String(d.id.dropFirst(3)), nil)
            } else if d.id.hasPrefix("ld:"), let bar = d.id.lastIndex(of: "|") {
                let make = String(d.id[d.id.index(d.id.startIndex, offsetBy: 3)..<bar])
                onSelect(make, String(d.id[d.id.index(after: bar)...]))
            }
        }
        .aspectRatio(1.45, contentMode: .fit)
        .frame(maxHeight: 560)
    }
}
