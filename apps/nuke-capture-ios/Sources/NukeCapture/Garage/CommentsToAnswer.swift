// CommentsToAnswer.swift — owner-only "Comments to answer" on the live lot page.
// Reads lot_comment_answer_drafts_v1 (deterministic question rules, templated evidence-bound drafts with
// citations and needs-owner prompts). The RPC refuses anyone but the vehicle owner, so visitors get an empty list.
// "Needs you" answers are written through record_owner_testimony_v1 as owner testimony, never as proof.

import SwiftUI
import UIKit

enum CommentsToAnswer {
    static let reader = "lot_comment_answer_drafts_v1"
    static let attribution = "Questions from this auction’s comments. Drafts quote only Nuke records and your own statements; copy and post them yourself."

    struct Citation: Decodable, Equatable {
        let kind: String
        let text: String?
        let statement: String?
        let code: String?
        let reading_kind: String?
        let claim: String?
        let component: String?
        let verdict: String?

        var line: String {
            switch kind {
            case "owner_testimony": return "Your statement: \(statement ?? "")"
            case "receipt_line": return "Receipt (purchase, not installation): \(text ?? "")"
            case "work_order_line": return "Work order: \(text ?? "")"
            case "code_reading": return "Read from photo: \((reading_kind ?? "").replacingOccurrences(of: "_", with: " ")) \(code ?? "")"
            case "claim_verdict": return "Claim check \(claim ?? "") / \(component ?? ""): \(verdict ?? "")"
            default: return text ?? kind
            }
        }
    }

    struct NeedsOwner: Decodable, Equatable, Hashable {
        let topic: String
        let prompt: String
    }

    struct Item: Decodable, Equatable, Identifiable {
        let comment_id: String
        let bat_comment_id: Int?
        let author: String?
        let question: String?
        let comment_url: String?
        let topics: [String]?
        let confidence: String?
        let draft: String?
        let citations: [Citation]?
        let needs_owner: [NeedsOwner]?
        let gallery_photo_refs: [Int]?
        /// When the comment was posted (the reader's posted_at); absent in older payloads.
        var posted_at: String? = nil

        var id: String { comment_id }

        var confidenceLabel: String {
            switch confidence {
            case "evidenced": return "Backed by records"
            case "partial_needs_owner": return "Partly backed · needs you"
            case "owner_testimony_only": return "Your statement only"
            default: return "Needs you"
            }
        }
    }

    struct Drafts: Decodable {
        let questions: Int?
        let items: [Item]?
    }

    static func load(auctionEventId: String) async -> [Item] {
        struct Params: Encodable { let p_auction_event_id: String; let p_limit: Int }
        do {
            let drafts: Drafts = try await SupabaseService.client
                .rpc(reader, params: Params(p_auction_event_id: auctionEventId, p_limit: 50))
                .execute().value
            return drafts.items ?? []
        } catch {
            NSLog("NukeCapture %@ failed: %@", reader, String(describing: error))
            return []
        }
    }

    /// Owner statement → owner testimony (origin owner, never proof).
    static func recordTestimony(vehicleId: String, topic: String, statement: String, commentId: String) async throws {
        struct Params: Encodable {
            let p_vehicle_id: String
            let p_topic: String
            let p_statement: String
            let p_source_comment_id: String
            let p_recorded_via: String
        }
        _ = try await SupabaseService.client
            .rpc("record_owner_testimony_v1", params: Params(p_vehicle_id: vehicleId, p_topic: topic,
                 p_statement: statement, p_source_comment_id: commentId, p_recorded_via: "ios_comments_to_answer"))
            .execute()
    }
}

struct CommentsToAnswerList: View {
    let items: [CommentsToAnswer.Item]
    let vehicleId: String?
    var onRecorded: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Comments to answer")
                .font(.nukeCardTitle)
                .foregroundStyle(.primary)
            Text(CommentsToAnswer.attribution)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 14) {
                ForEach(items) { item in
                    CommentToAnswerRow(item: item, vehicleId: vehicleId, onRecorded: onRecorded)
                }
            }
        }
        .padding(.top, 6)
        .accessibilityIdentifier("commentsToAnswer")
    }
}

private struct CommentToAnswerRow: View {
    let item: CommentsToAnswer.Item
    let vehicleId: String?
    let onRecorded: () -> Void
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                VehicleSourceMark(label: "bat")
                Text(item.author ?? "Commenter")
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Spacer(minLength: 0)
                Text(item.confidenceLabel)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            if let q = item.question {
                Text(q).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if let refs = item.gallery_photo_refs, !refs.isEmpty {
                Text("Mentions gallery photo \(refs.map(String.init).joined(separator: ", "))")
                    .font(.caption2).foregroundStyle(.tertiary)
            }
            if let draft = item.draft {
                Text(draft).font(.footnote).foregroundStyle(.primary).fixedSize(horizontal: false, vertical: true)
                Button(copied ? "Copied" : "Copy draft") {
                    UIPasteboard.general.string = draft
                    copied = true
                }
                .font(.caption.weight(.semibold))
                .buttonStyle(.bordered)
                .accessibilityIdentifier("commentsToAnswer.copy.\(item.id)")
            }
            if let cites = item.citations, !cites.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(cites.prefix(6).enumerated()), id: \.offset) { _, cite in
                        Text(cite.line).font(.caption2).foregroundStyle(.tertiary).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            if let vehicleId, let needs = item.needs_owner {
                ForEach(needs, id: \.self) { need in
                    NeedsYouPrompt(need: need, vehicleId: vehicleId, commentId: item.id, onRecorded: onRecorded)
                }
            }
        }
        .accessibilityElement(children: .contain)
    }
}

private struct NeedsYouPrompt: View {
    let need: CommentsToAnswer.NeedsOwner
    let vehicleId: String
    let commentId: String
    let onRecorded: () -> Void
    @State private var text = ""
    @State private var state: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Needs you: \(need.prompt)")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
            TextField("Your answer (saved as your statement, not proof)", text: $text, axis: .vertical)
                .font(.caption)
                .textFieldStyle(.roundedBorder)
            HStack {
                Button("Save statement") {
                    let statement = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard statement.count >= 3 else { return }
                    Task {
                        do {
                            try await CommentsToAnswer.recordTestimony(vehicleId: vehicleId, topic: need.topic,
                                                                        statement: statement, commentId: commentId)
                            state = "Saved"
                            text = ""
                            onRecorded()
                        } catch {
                            state = "Could not save"
                        }
                    }
                }
                .font(.caption.weight(.semibold))
                .buttonStyle(.bordered)
                .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).count < 3)
                if let state { Text(state).font(.caption2).foregroundStyle(.secondary) }
            }
        }
        .accessibilityIdentifier("commentsToAnswer.needs.\(commentId).\(need.topic)")
    }
}
