// Diagnostics.swift — the thing that notices a degradation happening.
//
// WHY THIS FILE EXISTS. This app had exactly zero logging, and five
// `try? await` call sites on the network path. `try?` erases the error, so a
// Codable `keyNotFound`, an HTTP 400, and a dead cellular link all produce the
// same thing: a screen that is quietly poorer than the record, with nothing
// anywhere saying so. The house rule (`.claude/rules/production-engineering.md`
// law 6, "silent failure is the house style of broken systems") asks that every
// fire-and-forget path also carry the thing that notices it failing. This is
// that thing for the client side.
//
// Deliberately small: os.Logger writes to the unified log, so a degradation is
// recoverable after the fact with
//   xcrun simctl spawn booted log show --last 5m --predicate 'subsystem == "ag.nuke.lofficiel"'
// and, on a real device, with a sysdiagnose. In DEBUG it also keeps the last
// few failures in memory so a surface can show the operator what it lost.

import Foundation
import os

enum Diagnostics {
    private static let log = Logger(subsystem: "ag.nuke.lofficiel", category: "organ")
    private static let timing = Logger(subsystem: "ag.nuke.lofficiel", category: "timing")

    /// A measured timing for the proof report: "TIMING <name> <ms> n=<count>".
    /// Read with `xcrun simctl spawn booted log stream --predicate 'category == "timing"'`.
    static func mark(_ name: String, since start: Date, count: Int = 0) {
        let ms = Int(Date().timeIntervalSince(start) * 1000)
        timing.notice("TIMING \(name, privacy: .public) \(ms, privacy: .public)ms n=\(count, privacy: .public)")
    }

    /// A degradation the user can SEE the consequence of but not the cause.
    /// `layer` is what the screen loses ("dossier", "map refresh"), `subject`
    /// the entity it was for, so a report names the row it happened on.
    static func degraded(_ layer: String, subject: String, _ error: Error) {
        let detail = describe(error)
        log.error("degraded \(layer, privacy: .public) subject=\(subject, privacy: .public) — \(detail, privacy: .public)")
        #if DEBUG
        recent.append("\(layer) · \(subject) · \(detail)")
        if recent.count > 20 { recent.removeFirst() }
        #endif
    }

    #if DEBUG
    /// The last degradations, newest last — for a debug surface, never shipped
    /// copy. A raw server string must never reach a guest (audit blocker #9).
    private(set) nonisolated(unsafe) static var recent: [String] = []
    #endif

    /// Name the CLASS of failure, because the classes want different fixes: a
    /// decode mismatch is ours to fix in the struct, a 4xx is the request
    /// shape, a timeout is the network. `try?` made all three look identical
    /// and cost an evening of bisecting the wrong one.
    static func describe(_ error: Error) -> String {
        switch error {
        case let e as DecodingError:
            switch e {
            case .keyNotFound(let key, let ctx):
                return "decode: missing key '\(key.stringValue)' at \(path(ctx))"
            case .typeMismatch(let type, let ctx):
                return "decode: expected \(type) at \(path(ctx))"
            case .valueNotFound(let type, let ctx):
                return "decode: null \(type) at \(path(ctx))"
            case .dataCorrupted(let ctx):
                return "decode: corrupted at \(path(ctx))"
            @unknown default:
                return "decode: \(e)"
            }
        case let e as URLError:
            return "network: \(e.code.rawValue) \(e.localizedDescription)"
        case let e as NSError where e.domain == "ConciergeService":
            return "organ: HTTP \(e.code) \(e.localizedDescription)"
        default:
            return String(describing: error)
        }
    }

    private static func path(_ ctx: DecodingError.Context) -> String {
        let p = ctx.codingPath.map(\.stringValue).joined(separator: ".")
        return p.isEmpty ? "<root>" : p
    }
}
