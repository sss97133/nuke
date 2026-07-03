// ClientComprehension.swift — the client, understood on the client.
//
// The discretion architecture's data half: everything the house learns about
// this client accretes HERE, on the device, in the app sandbox — never
// server-side, never exposed to a provider. What leaves the phone is only
// what the client's own request carries. (The operator's line: we use what
// Apple gives us to build a comprehension; the anon whale stays anon.)
//
// Signals are cheap, factual, dated events — the same observation grammar as
// the mainframe, one storey down: (kind, subject, detail, at). The summary
// the harness feeds the on-device model is derived, never stored.

import Foundation
import GRDB

enum ClientComprehension {
    /// Record one factual signal. Fire-and-forget; never blocks UI.
    static func note(_ kind: String, _ subject: String, detail: String? = nil) {
        LocalBriefStore.shared.noteSignal(kind: kind, subject: subject, detail: detail)
    }

    /// The comprehension digest the on-device model reads: recent interests,
    /// chosen items, party facts — terse, factual, derived fresh each time.
    static func digest(guestName: String) -> String {
        let signals = LocalBriefStore.shared.recentSignals(limit: 60)
        guard !signals.isEmpty || !guestName.isEmpty else { return "New client; nothing known yet." }
        var lines: [String] = []
        if !guestName.isEmpty { lines.append("Client name: \(guestName)") }
        let viewed = signals.filter { $0.kind == "viewed" }.map(\.subject)
        if !viewed.isEmpty {
            var counts: [String: Int] = [:]
            for v in viewed { counts[v, default: 0] += 1 }
            let top = counts.sorted { $0.value > $1.value }.prefix(8)
                .map { $0.value > 1 ? "\($0.key) ×\($0.value)" : $0.key }
            lines.append("Recently examined: \(top.joined(separator: ", "))")
        }
        let chosen = signals.filter { $0.kind == "chose" }
        if !chosen.isEmpty {
            lines.append("Has chosen items at: \(Set(chosen.map(\.subject)).joined(separator: ", "))")
        }
        let requested = signals.filter { $0.kind == "requested" }
        if !requested.isEmpty {
            lines.append("Open requests: \(requested.prefix(5).map(\.subject).joined(separator: "; "))")
        }
        return lines.isEmpty ? "New client; nothing known yet." : lines.joined(separator: "\n")
    }
}
