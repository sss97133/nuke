import Foundation

struct IslandRequest: Codable, Identifiable, Hashable {
    let id: UUID
    let kind: String           // villa | restaurant | event | harbour | product | piece …
    let subject: String        // what was asked for, in words
    var context: [String: String]
    let createdAt: Date
    var status: String         // local: "sending" | "unsent"; server: the ladder
    // Earlier releases saved the phone's clock as updatedAt. Leave that
    // field out of decoding so the first server response can correct it.
    var serverUpdatedAt: Date?
    var houseReply: String?
    var houseReplyAt: Date?
    var pendingMessage: String?
    var guideMessage: String?
    // Nil is an older install. Its unsent requests may have reached the house.
    var submissionAttempted: Bool?
    var localDraft: Bool { status == "unsent" && submissionAttempted == false }
    var needsStatus: Bool { status != "sending" && !localDraft }
    var isGuide: Bool { kind == "island_event" || kind == "island_consult" }
    var placement: String? {
        guard isGuide, ["order_confirmed","delivery_in_process","delivered"].contains(status),
              let title = context["desk_title"], let venue = context["desk_place"],
              let day = context["desk_day"], IslandDay.date(day) != nil else { return nil }
        var timing = ""
        if let arrival = context["desk_arrival_day"], let at = context["desk_arrival_time"],
           IslandDay.date(arrival) != nil, IslandDay.clock(arrival,at) != nil {
            timing = "Arrive " + IslandDay.label(arrival,"d MMM yyyy") + " at " + at + " island time"
        } else if let start = context["desk_start"], IslandDay.clock(day,start) != nil {
            timing = "Programme from " + start + " island time"
        }
        return [title, venue, IslandDay.label(day,"d MMM yyyy"), timing]
            .filter { !$0.isEmpty }.joined(separator:" · ")
    }
}

struct IslandStatus: Decodable {
    let id: UUID; let status: String?; let updated_at: Date?
    let house_reply: String?; let house_reply_at: Date?
    // Other surfaces may also have nested, non-string context fields.
    struct Placement: Decodable {
        let desk_event, desk_place, desk_title, desk_day, desk_start, desk_arrival_day, desk_arrival_time: String?
    }
    let context: Placement?
}

extension IslandRequest {
    // The creation receipt proves delivery, not when the desk last updated
    // this request. A retry may return a status that already has a reply.
    mutating func acknowledge(_ status: String) {
        self.status = status
        submissionAttempted = true
        pendingMessage = nil
        serverUpdatedAt = nil
    }

    mutating func apply(_ row: IslandStatus) -> Bool {
        guard id == row.id, needsStatus else { return false }
        if let latest = serverUpdatedAt {
            guard let incoming = row.updated_at, incoming >= latest else { return false }
        }
        guard let state = row.status, !state.isEmpty else { return false }
        pendingMessage = nil
        status = state
        submissionAttempted = true
        serverUpdatedAt = row.updated_at
        houseReply = row.house_reply
        houseReplyAt = row.house_reply_at
        if isGuide, let assignment = row.context {
            context["desk_event"] = assignment.desk_event
            context["desk_place"] = assignment.desk_place
            context["desk_title"] = assignment.desk_title
            context["desk_day"] = assignment.desk_day
            context["desk_start"] = assignment.desk_start
            context["desk_arrival_day"] = assignment.desk_arrival_day
            context["desk_arrival_time"] = assignment.desk_arrival_time
        }
        return true
    }
}

extension IslandRequest {
    /// A boutique uses its organization ID as the slug. Match the web shop's
    /// keys so two items with the same label remain distinct at the desk.
    static func inquiryContext(kind: String, subject: String, slug: String,
                               page: Int, productID: String?) -> [String: String] {
        var context = ["slug": slug, "page": String(page), "unit": "\(kind):\(subject)"]
        guard kind == "product", let productID,
              UUID(uuidString: slug) != nil, UUID(uuidString: productID) != nil else { return context }
        context["unit"] = "org:\(slug)"
        context["org_id"] = slug
        context["product_id"] = productID
        context["guide_key"] = "product:\(productID)"
        return context
    }
}
