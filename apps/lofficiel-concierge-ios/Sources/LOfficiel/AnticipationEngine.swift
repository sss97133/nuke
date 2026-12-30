// AnticipationEngine.swift — the on-device T0 anticipation organ.
//
// FORKED from the IgnitionEngine idea (a first-run computation that needs no
// server): the dependency-closure of a brief over the cached rules graph,
// pure Swift, no auth, no network. This is the local twin of the edge
// function's decompose() — same algorithm, same output shape — so what the
// client sees offline is exactly what the mainframe would derive.
//
// The graph CONTENT is operator testimony (Philippe seeds dependency_rules);
// this engine only walks it. Empty cache → the closure is exactly the
// explicit asks: anticipation renders nothing rather than a guess (C0).

import Foundation

enum AnticipationEngine {
    struct Node: Equatable, Identifiable {
        let need: String
        let via: String        // 'brief' or the trigger need that implied it
        let relation: String   // 'ask' | 'requires' | 'suggests'
        let depth: Int
        var id: String { need }
    }

    /// Transitive closure, cycle-safe, breadth-first — identical semantics to
    /// concierge-ground's decompose().
    static func closure(needs: [String], rules: [ConciergeService.Rule]) -> [Node] {
        var tree: [Node] = []
        var seen = Set<String>()
        var queue: [Node] = needs.map { Node(need: $0, via: "brief", relation: "ask", depth: 0) }

        while !queue.isEmpty {
            let node = queue.removeFirst()
            if seen.contains(node.need) { continue }
            seen.insert(node.need)
            tree.append(node)
            for r in rules where r.trigger_need == node.need && !seen.contains(r.implies_need) {
                queue.append(Node(need: r.implies_need, via: node.need,
                                  relation: r.relation, depth: node.depth + 1))
            }
        }
        return tree
    }

    /// Only the ANTICIPATED lines (depth > 0) — what the system thought of
    /// before the client asked. The explicit asks are already on screen.
    static func anticipated(needs: [String], rules: [ConciergeService.Rule]) -> [Node] {
        closure(needs: needs, rules: rules).filter { $0.depth > 0 }
    }
}
