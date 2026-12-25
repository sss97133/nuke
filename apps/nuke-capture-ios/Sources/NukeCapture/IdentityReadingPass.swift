import Foundation
import Supabase

/// What one pass of on-device readings left on the server, photo by photo. A refusal holds only the
/// photos it concerns: they stay in the follow-up queue and their group-mates are still retained.
struct IdentityReadingPass {
    enum Reply: Equatable {
        case retained
        /// The server answered and wrote no reading. `held` is what it named, possibly nothing.
        case refused(reason: String, held: Set<String>)
        case failed(code: Int)
        case unreachable
    }

    /// An outage must not cost one call per queued photo.
    static let maxConsecutiveFailures = 6

    private(set) var retained = Set<String>()
    /// Photos held, by the server's reason.
    private(set) var refusals: [String: Int] = [:]
    /// Photos the server refused by name or when sent alone. A group refused whole and never split proves
    /// nothing about each photo, and neither does an outage.
    private(set) var held = Set<String>()
    private(set) var stopped = false
    private var consecutiveFailures = 0
    /// Whole groups refused in a row with no photo named. Sending those singly learns nothing new.
    static let maxUnnamedGroups = 3
    private var unnamedGroups = 0

    mutating func record(_ ids: [String], splitRefused: Bool, send: ([String]) async -> Reply) async {
        guard !ids.isEmpty, !stopped else { return }
        let reason: String, rest: [[String]]
        switch await send(ids) {
        case .retained:
            consecutiveFailures = 0
            unnamedGroups = 0
            retained.formUnion(ids)
            return
        case .refused(let why, let named):
            consecutiveFailures = 0
            reason = why
            held.formUnion(ids.count == 1 ? Set(ids) : named.intersection(ids))
            let others = ids.filter { !named.contains($0) }
            if named.isEmpty, splitRefused, ids.count > 1, unnamedGroups >= Self.maxUnnamedGroups {
                refusals[reason, default: 0] += ids.count
                return
            }
            rest = others.count == ids.count ? ids.map { [$0] } : others.isEmpty ? [] : [others]
        case .failed(let code):
            reason = "http_\(code)"
            consecutiveFailures += 1
            stopped = consecutiveFailures >= Self.maxConsecutiveFailures || code == 401 || code == 403 || code == 429
            rest = ids.map { [$0] }
        case .unreachable:
            reason = "unreachable"
            stopped = true
            rest = []
        }
        guard splitRefused, ids.count > 1, !stopped else {
            refusals[reason, default: 0] += ids.count
            return
        }
        let held = ids.count - rest.reduce(0) { $0 + $1.count }
        if held > 0 { refusals[reason, default: 0] += held }
        let before = retained.count
        for part in rest {
            guard !Task.isCancelled else { return }
            await record(part, splitRefused: true, send: send)
        }
        if rest.count == ids.count { unnamedGroups = retained.count == before ? unnamedGroups + 1 : 0 }
    }

    static func reply(_ response: AnyJSON, imageIDs: [String]) -> Reply {
        if AttributionEngine.identityReadingAcknowledged(response, imageIDs: imageIDs) { return .retained }
        guard case .object(let object) = response else { return .refused(reason: "response_invalid", held: []) }
        func text(_ key: String) -> String? { if case .string(let value)? = object[key] { return value }; return nil }
        var held = Set<String>()
        if case .array(let ids)? = object["refused_image_ids"] {
            for case .string(let id) in ids where imageIDs.contains(id) { held.insert(id) }
        }
        return .refused(reason: text("refusal_detail") ?? text("refusal") ?? "response_invalid", held: held)
    }
}
