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

    /// When a photo whose reading was not retained is asked about again.
    enum Hold: Equatable {
        case aboutPhoto, shortRetry

        /// `named` is true when the server named this photo. Its reasons about the photo wait a day;
        /// storage errors, outages and reasons this build does not know are tried again soon.
        static func after(reason: String, named: Bool) -> Hold {
            switch reason {
            case "source_changed_or_unqualified", "subject_privacy_source_held", "subject_privacy_bytes_invalid": .aboutPhoto
            // Older servers also answer this, unnamed, for a storage error.
            case "source_not_ready": named ? .aboutPhoto : .shortRetry
            default: .shortRetry
            }
        }
    }

    /// An outage must not cost one call per queued photo.
    static let maxConsecutiveFailures = 6

    private(set) var retained = Set<String>()
    /// Photos held, by the server's reason.
    private(set) var refusals: [String: Int] = [:]
    /// Every photo sent and not retained. One not reached is not here.
    private(set) var held: [String: Hold] = [:]
    /// Photos whose group had not started when time ran out. They were not asked about.
    private(set) var unreached = Set<String>()
    private(set) var stopped = false
    private var consecutiveFailures = 0
    /// Whole groups refused in a row with no photo named. Sending those singly learns nothing new.
    static let maxUnnamedGroups = 3
    private var unnamedGroups = 0

    /// A group that needs every reading retained cannot complete while one photo waits. The queue's own
    /// groups are only transport and are always sent.
    static func shouldSend(_ ids: [String], waiting: Set<String>, splitRefused: Bool) -> Bool {
        splitRefused || waiting.isDisjoint(with: ids)
    }

    /// Sends each group in requests of at most three photos. Time is checked only between groups.
    mutating func send(_ groups: [(anchor: String, ids: [String])], present: Set<String>, waiting: Set<String>, splitRefused: Bool,
                       mayStart: () -> Bool, mayContinue: () -> Bool, send: ([String]) async -> Reply) async {
        for group in groups where Self.shouldSend(group.ids, waiting: waiting, splitRefused: splitRefused) {
            guard mayStart() else { unreached.formUnion(group.ids); continue }
            let remaining = group.ids.filter { present.contains($0) && $0 != group.anchor }
            let batches = remaining.isEmpty ? [[group.anchor]] : stride(from: 0, to: remaining.count, by: 2).map {
                [group.anchor] + Array(remaining[$0..<min($0 + 2, remaining.count)])
            }
            for ids in batches where ids.count <= 3 {
                guard mayContinue() else { return }
                await record(ids, splitRefused: splitRefused, send: send)
                if stopped { return }
            }
        }
    }

    mutating func record(_ ids: [String], splitRefused: Bool, send: ([String]) async -> Reply) async {
        guard !ids.isEmpty, !stopped else { return }
        let reason: String, rest: [[String]]
        switch await send(ids) {
        case .retained:
            consecutiveFailures = 0
            unnamedGroups = 0
            retained.formUnion(ids)
            for id in ids { held[id] = nil }
            return
        case .refused(let why, let named):
            consecutiveFailures = 0
            reason = why
            // A reason given to a whole group with no photo named says nothing about each photo.
            for id in ids {
                let own = named.contains(id) || ids.count == 1
                held[id] = own ? .after(reason: why, named: named.contains(id)) : .shortRetry
            }
            let others = ids.filter { !named.contains($0) }
            if named.isEmpty, splitRefused, ids.count > 1, unnamedGroups >= Self.maxUnnamedGroups {
                refusals[reason, default: 0] += ids.count
                return
            }
            rest = others.count == ids.count ? ids.map { [$0] } : others.isEmpty ? [] : [others]
        case .failed(let code):
            reason = "http_\(code)"
            for id in ids { held[id] = .shortRetry }
            consecutiveFailures += 1
            stopped = consecutiveFailures >= Self.maxConsecutiveFailures || code == 401 || code == 403 || code == 429
            rest = ids.map { [$0] }
        case .unreachable:
            reason = "unreachable"
            for id in ids { held[id] = .shortRetry }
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
