// possible_buyers_v1 — a named, versioned, deterministic reader over
// auction_comments for the active auction. Bidders (highest latest bid first,
// high bidder first), then question-askers, then other commenters. Each
// username appears once. Rows are BaT identities, never Nuke accounts.

import Foundation

enum PossibleBuyers {
    static let reader = "possible_buyers_v1"
    static let version = 1

    enum Role: String, Equatable {
        case leadingBid
        case bid
        case question
        case comment

        var evidenceKind: String {
            switch self {
            case .leadingBid: return "Leading bid"
            case .bid: return "Bid"
            case .question: return "Asked a question"
            case .comment: return "Commented"
            }
        }
    }

    enum Confidence: String, Equatable {
        case high
        case mediumHigh
        case medium
        case lower

        var label: String {
            switch self {
            case .high: return "High"
            case .mediumHigh: return "Medium-high"
            case .medium: return "Medium"
            case .lower: return "Lower"
            }
        }

        static func of(_ role: Role) -> Confidence {
            switch role {
            case .leadingBid: return .high
            case .bid: return .mediumHigh
            case .question: return .medium
            case .comment: return .lower
            }
        }
    }

    struct Comment: Equatable {
        let id: String
        let auctionEventId: String?
        let sourceURL: String?
        let author: String?
        let text: String?
        let type: String?
        let bidAmount: Double?
        let postedAt: String?
    }

    struct Row: Equatable, Identifiable {
        let username: String
        let role: Role
        let confidence: Confidence
        let evidence: String
        let bidAmount: Double?
        let at: Date?
        /// Source mark for the listing venue, e.g. "bat". Never a Nuke user badge.
        let sourceMarkLabel: String

        var id: String { username.lowercased() }
        var confidenceLine: String { "\(confidence.label) · \(role.evidenceKind)" }
    }

    /// Attribution shown under the list so a BaT handle is never read as a Nuke user.
    static let attribution = "BaT usernames from this auction’s comments. These are not Nuke accounts."

    /// v1 ranking over comments for one active auction.
    static func rows(comments: [Comment], auctionEventId: String?, sourceURLs: Set<String> = []) -> [Row] {
        let scoped = comments.filter { comment in
            if let auctionEventId, let id = comment.auctionEventId, !id.isEmpty {
                return id.lowercased() == auctionEventId.lowercased()
            }
            if sourceURLs.isEmpty { return auctionEventId == nil || comment.auctionEventId == nil }
            guard let url = LiveListingURL.canonical(comment.sourceURL) else { return false }
            return sourceURLs.contains(url) || sourceURLs.contains(url + "/")
        }

        var groups: [String: [Comment]] = [:]
        var displayName: [String: String] = [:]
        for comment in scoped {
            guard let key = normalizeAuthor(comment.author) else { continue }
            guard !isSkippedType(comment.type) else { continue }
            groups[key, default: []].append(comment)
            if displayName[key] == nil { displayName[key] = comment.author?.trimmingCharacters(in: .whitespacesAndNewlines) }
        }

        var drafts: [Draft] = []
        for (key, entries) in groups {
            let bids = entries.compactMap { entry -> (Comment, Double, Date?)? in
                guard isBid(entry), let amount = positive(entry.bidAmount) else { return nil }
                return (entry, amount, ProfileClock.date(entry.postedAt))
            }
            if let best = bids.max(by: {
                if $0.1 != $1.1 { return $0.1 < $1.1 }
                return ($0.2 ?? .distantPast) < ($1.2 ?? .distantPast)
            }) {
                drafts.append(Draft(key: key, role: .bid, bidAmount: best.1, at: best.2,
                                    evidence: bidEvidence(amount: best.1, at: best.2),
                                    username: displayName[key] ?? key))
                continue
            }
            if let question = latest(entries.filter(isQuestion)) {
                drafts.append(Draft(key: key, role: .question, bidAmount: nil,
                                    at: ProfileClock.date(question.postedAt),
                                    evidence: textEvidence(prefix: "Asked", text: question.text),
                                    username: displayName[key] ?? key))
                continue
            }
            if let comment = latest(entries) {
                drafts.append(Draft(key: key, role: .comment, bidAmount: nil,
                                    at: ProfileClock.date(comment.postedAt),
                                    evidence: textEvidence(prefix: nil, text: comment.text),
                                    username: displayName[key] ?? key))
            }
        }

        let bidders = drafts.filter { $0.role == .bid }
            .sorted { lhs, rhs in
                if lhs.bidAmount != rhs.bidAmount { return (lhs.bidAmount ?? 0) > (rhs.bidAmount ?? 0) }
                if lhs.at != rhs.at { return (lhs.at ?? .distantPast) > (rhs.at ?? .distantPast) }
                return lhs.key < rhs.key
            }
        var ranked: [Draft] = []
        for (index, draft) in bidders.enumerated() {
            var row = draft
            if index == 0 { row.role = .leadingBid }
            ranked.append(row)
        }
        ranked += drafts.filter { $0.role == .question }.sorted(by: laterThenName)
        ranked += drafts.filter { $0.role == .comment }.sorted(by: laterThenName)

        return ranked.map { draft in
            Row(username: draft.username, role: draft.role, confidence: .of(draft.role),
                evidence: draft.evidence, bidAmount: draft.bidAmount, at: draft.at,
                sourceMarkLabel: "bat")
        }
    }

    // MARK: Private

    private struct Draft {
        let key: String
        var role: Role
        let bidAmount: Double?
        let at: Date?
        let evidence: String
        let username: String
    }

    private static func laterThenName(_ lhs: Draft, _ rhs: Draft) -> Bool {
        if lhs.at != rhs.at { return (lhs.at ?? .distantPast) > (rhs.at ?? .distantPast) }
        return lhs.key < rhs.key
    }

    private static func normalizeAuthor(_ raw: String?) -> String? {
        let name = raw?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !name.isEmpty else { return nil }
        let lower = name.lowercased()
        if lower == "anonymous" || lower == "unknown" { return nil }
        if lower.hasSuffix("(the seller)") { return nil }
        return lower
    }

    private static func isSkippedType(_ raw: String?) -> Bool {
        switch (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "seller_response", "bat-bid-reserve", "bat-rnm-accepted",
             "bat-bid-canceled", "canceled":
            return true
        default:
            return false
        }
    }

    private static func isBid(_ comment: Comment) -> Bool {
        let type = (comment.type ?? "").lowercased()
        if type == "bid" || type == "bat-bid" { return positive(comment.bidAmount) != nil }
        return false
    }

    private static func isQuestion(_ comment: Comment) -> Bool {
        let type = (comment.type ?? "").lowercased()
        return type == "question" || type == "bat-question"
    }

    private static func latest(_ comments: [Comment]) -> Comment? {
        comments.max { a, b in
            (ProfileClock.date(a.postedAt) ?? .distantPast) < (ProfileClock.date(b.postedAt) ?? .distantPast)
        }
    }

    private static func positive(_ value: Double?) -> Double? {
        guard let value, value > 0, value.isFinite else { return nil }
        return value
    }

    private static func bidEvidence(amount: Double, at: Date?) -> String {
        var parts: [String] = []
        if let money = NukeDisplay.money(amount) { parts.append("\(money) bid") }
        if let at { parts.append(at.formatted(date: .abbreviated, time: .shortened)) }
        return parts.joined(separator: " · ")
    }

    private static func textEvidence(prefix: String?, text: String?) -> String {
        let snippet = snippet(text)
        if let prefix, !snippet.isEmpty { return "\(prefix): \(snippet)" }
        if !snippet.isEmpty { return snippet }
        return prefix ?? "Commented"
    }

    static func snippet(_ text: String?, limit: Int = 80) -> String {
        let collapsed = (text ?? "").replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !collapsed.isEmpty else { return "" }
        if collapsed.count <= limit { return collapsed }
        let end = collapsed.index(collapsed.startIndex, offsetBy: limit)
        return String(collapsed[..<end]).trimmingCharacters(in: .whitespacesAndNewlines) + "…"
    }
}
