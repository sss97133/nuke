// HouseModel.swift — the sandboxed harness.
//
// Apple's on-device foundation model (FoundationModels, iOS 26) is the
// client-side brain: free, private, no key, no network — the sandboxed call
// the operator asked for. The model is commodity; the EDGE is what we feed
// it: the client's on-device comprehension + the house's need vocabulary,
// and downstream the grounded substrate (every claim with DNA). The harness
// has one job: turn what the client says into a structured brief the organ
// can ground — actually getting the client what they need, not chatting.
//
// Unavailable (pre-A17 devices, Apple Intelligence off) degrades honestly:
// the composer falls back to the chip vocabulary; nothing dead is shown.

import Foundation
import FoundationModels

private extension String {
    func ifEmpty(_ sub: String) -> String { isEmpty ? sub : self }
}

@Generable
struct BriefDraft {
    @Guide(description: "Need slugs, only from: villa_stay, chef, yacht_day, transport, provisioning, experience, dining, shopping")
    var needs: [String]
    @Guide(description: "Party size if stated or clearly implied, else null")
    var guests: Int?
    @Guide(description: "Arrival date yyyy-MM-dd if stated, else null")
    var arrival: String?
    @Guide(description: "Departure date yyyy-MM-dd if stated, else null")
    var departure: String?
    @Guide(description: "Everything specific the client asked for, verbatim details preserved — names, dishes, occasions, constraints")
    var notes: String?
}

enum HouseModel {
    static var isAvailable: Bool {
        SystemLanguageModel.default.availability == .available
    }

    /// One utterance → a structured brief, composed with the client's local
    /// comprehension in context. Nothing here invents facts about the island;
    /// the brief flows into the organ, which grounds every claim or demotes
    /// it honestly.
    static func composeBrief(utterance: String, guestName: String) async throws -> ConciergeService.Brief {
        let digest = ClientComprehension.digest(guestName: guestName)
        let slugs = Config.needVocabulary.map(\.slug).joined(separator: ", ")
        let session = LanguageModelSession(instructions: """
        You are the composing hand of a St Barth concierge house. Turn the \
        client's words into a structured brief. Use ONLY these need slugs: \(slugs). \
        Choose every need the words imply (dinner → dining; boat → yacht_day; \
        a week's stay → villa_stay). Preserve the client's specifics verbatim \
        in notes. Never invent dates, party sizes, or preferences not stated \
        or clearly implied by the context below.

        What the house knows of this client (private, on this device only):
        \(digest)

        Live on the island right now (dated, sourced pulses — usable):
        \(ConciergeService.livePulse.map { "\($0.headline)" }.joined(separator: "; ").ifEmpty("nothing on the pulse"))
        """)
        let draft = try await session.respond(generating: BriefDraft.self) {
            utterance
        }.content

        let known = Set(Config.needVocabulary.map(\.slug))
        let needs = draft.needs.filter { known.contains($0) }
        return ConciergeService.Brief(
            needs: needs.isEmpty ? ["dining"] : needs,
            guests: draft.guests,
            arrival: draft.arrival,
            departure: draft.departure,
            budget_weekly: nil,
            notes: draft.notes.map { "\($0) — as told to the house" }
        )
    }
}
