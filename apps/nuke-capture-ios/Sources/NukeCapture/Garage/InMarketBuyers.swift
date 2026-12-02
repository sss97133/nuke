// in_market_buyers_v1 — a named, versioned, deterministic matcher over
// auction_comments on similar lots. Given a garage vehicle, ranks BaT
// usernames likely to buy it. Rows are BaT identities, never Nuke accounts.
// Owner-only: the SQL function returns no rows to anyone but the owner
// (or service_role), and this list is only mounted on owner surfaces.

import Foundation

enum InMarketBuyers {
    static let reader = "in_market_buyers_v1"
    static let version = 1

    /// Attribution so a BaT handle is never read as a Nuke user.
    static let attribution = "BaT usernames matched from bids on similar lots. These are not Nuke accounts."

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

        /// in_market_buyers_v1 score bands. Kept here so the list stays
        /// deterministic when the RPC is unavailable and tests fixture rows.
        static func of(score: Int) -> Confidence {
            if score >= 350 { return .high }
            if score >= 280 { return .mediumHigh }
            if score >= 200 { return .medium }
            return .lower
        }
    }

    struct Row: Equatable, Identifiable, Decodable {
        let username: String
        let score: Int
        let lotsBid: Int
        let maxBid: Double?
        let wins: Int
        let losses: Int
        let seriousLostClose: Int
        let alreadyOnSubject: Bool
        let subjectMaxBid: Double?
        let stillInMarket: Bool
        let recentWinner: Bool
        let latestActivity: Date?
        let reasons: String
        let evidence: String?
        let evidenceCommentIds: [String]
        let sourceMarkLabel: String
        let matchRank: Int

        var id: String { username.lowercased() }
        var confidence: Confidence { .of(score: score) }

        var confidenceLine: String {
            var parts = ["\(confidence.label) · in-market"]
            if alreadyOnSubject { parts.append("already on this listing") }
            if recentWinner { parts.append("recent similar win") }
            return parts.joined(separator: " · ")
        }

        enum CodingKeys: String, CodingKey {
            case username, score, wins, losses, reasons, evidence
            case lotsBid = "lots_bid"
            case maxBid = "max_bid"
            case seriousLostClose = "serious_lost_close"
            case alreadyOnSubject = "already_on_subject"
            case subjectMaxBid = "subject_max_bid"
            case stillInMarket = "still_in_market"
            case recentWinner = "recent_winner"
            case latestActivity = "latest_activity"
            case evidenceCommentIds = "evidence_comment_ids"
            case sourceMarkLabel = "source_mark_label"
            case matchRank = "match_rank"
        }

        init(username: String, score: Int, lotsBid: Int, maxBid: Double?, wins: Int, losses: Int,
             seriousLostClose: Int, alreadyOnSubject: Bool, subjectMaxBid: Double?,
             stillInMarket: Bool, recentWinner: Bool, latestActivity: Date?,
             reasons: String, evidence: String?, evidenceCommentIds: [String],
             sourceMarkLabel: String = "bat", matchRank: Int) {
            self.username = username
            self.score = score
            self.lotsBid = lotsBid
            self.maxBid = maxBid
            self.wins = wins
            self.losses = losses
            self.seriousLostClose = seriousLostClose
            self.alreadyOnSubject = alreadyOnSubject
            self.subjectMaxBid = subjectMaxBid
            self.stillInMarket = stillInMarket
            self.recentWinner = recentWinner
            self.latestActivity = latestActivity
            self.reasons = reasons
            self.evidence = evidence
            self.evidenceCommentIds = evidenceCommentIds
            self.sourceMarkLabel = sourceMarkLabel
            self.matchRank = matchRank
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            username = try c.decode(String.self, forKey: .username)
            score = try c.decode(Int.self, forKey: .score)
            lotsBid = try c.decodeIfPresent(Int.self, forKey: .lotsBid) ?? 0
            maxBid = Self.flexibleDouble(c, .maxBid)
            wins = try c.decodeIfPresent(Int.self, forKey: .wins) ?? 0
            losses = try c.decodeIfPresent(Int.self, forKey: .losses) ?? 0
            seriousLostClose = try c.decodeIfPresent(Int.self, forKey: .seriousLostClose) ?? 0
            alreadyOnSubject = try c.decodeIfPresent(Bool.self, forKey: .alreadyOnSubject) ?? false
            subjectMaxBid = Self.flexibleDouble(c, .subjectMaxBid)
            stillInMarket = try c.decodeIfPresent(Bool.self, forKey: .stillInMarket) ?? false
            recentWinner = try c.decodeIfPresent(Bool.self, forKey: .recentWinner) ?? false
            latestActivity = try c.decodeIfPresent(Date.self, forKey: .latestActivity)
            reasons = try c.decodeIfPresent(String.self, forKey: .reasons) ?? ""
            evidence = try c.decodeIfPresent(String.self, forKey: .evidence)
            if let ids = try c.decodeIfPresent([String].self, forKey: .evidenceCommentIds) {
                evidenceCommentIds = ids
            } else if let ids = try c.decodeIfPresent([UUID].self, forKey: .evidenceCommentIds) {
                evidenceCommentIds = ids.map { $0.uuidString.lowercased() }
            } else {
                evidenceCommentIds = []
            }
            sourceMarkLabel = try c.decodeIfPresent(String.self, forKey: .sourceMarkLabel) ?? "bat"
            matchRank = try c.decodeIfPresent(Int.self, forKey: .matchRank) ?? 0
        }

        private static func flexibleDouble(_ c: KeyedDecodingContainer<CodingKeys>, _ key: CodingKeys) -> Double? {
            if let value = try? c.decode(Double.self, forKey: key) { return value }
            if let value = try? c.decode(Int.self, forKey: key) { return Double(value) }
            if let raw = try? c.decode(String.self, forKey: key), let value = Double(raw) { return value }
            return nil
        }

        /// One-line evidence for the list: reasons first, already-on-listing when true.
        var displayEvidence: String {
            var parts: [String] = []
            if alreadyOnSubject {
                if let amount = subjectMaxBid, let money = NukeDisplay.money(amount) {
                    parts.append("Already on this listing at \(money)")
                } else {
                    parts.append("Already on this listing")
                }
            }
            if !reasons.isEmpty { parts.append(reasons) }
            return parts.joined(separator: ". ")
        }
    }
}
