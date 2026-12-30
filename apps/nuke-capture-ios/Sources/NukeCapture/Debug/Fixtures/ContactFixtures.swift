// ContactFixtures.swift — Contact via Nuke JSON for tests. DEBUG-only (unit tests and the UI-test fixture backend); never compiled into Release.
// Keys mirror pg_get_functiondef (my_contact_requests, contact_request_item, contact_thread_read,
// request_contact and the readers' contact blocks) on 2026-10-19; values synthetic. Nothing here
// is ever sent to production.

#if DEBUG
import Foundation

enum ContactFixtures {
    static let profileId = "00000000-0000-4000-8000-0000000000c1"

    static let availableBlock = """
    {"action":"contact_via_nuke","available":true,
     "request":{"writer":"request_contact","context_kind":"profile","context_id":"\(profileId)",
                "recipient_user_id":"\(profileId)","recipient_actor_id":null},
     "basis":"contact between users is brokered by Nuke; contact fields are never exposed"}
    """

    static let unavailableBlock = """
    {"action":"contact_via_nuke","available":false,
     "request":{"writer":"request_contact","context_kind":"work_order","context_id":"00000000-0000-4000-8000-000000000001"}}
    """

    static let requirementBlock = """
    {"action":"contact_via_nuke","available":true,
     "request":{"writer":"request_contact","context_kind":"requirement","context_id":"requirement_id of the row"}}
    """

    private static func item(id: String, direction: String, counterpart: String, status: String, actions: String,
                             context: String, message: String, messages: Int) -> String {
        """
        {"request_id":"\(id)","direction":"\(direction)","counterpart":\(counterpart),"recipient_kind":"user",
         "context":\(context),"message":"\(message)","status":"\(status)","created_at":"2026-10-19T08:00:00Z",
         "responded_at":null,"withdrawn_at":null,"thread":{"messages":\(messages),"last_message_at":null},"actions":\(actions)}
        """
    }

    static func incomingRequest(status: String) -> String {
        let actions: String
        switch status {
        case "pending": actions = #"["respond_contact_request"]"#
        case "accepted": actions = #"["post_contact_message"]"#
        default: actions = "[]"
        }
        return item(id: "00000000-0000-4000-8000-00000000c001", direction: "incoming",
             counterpart: #"{"kind":"user","profile_id":"p2","handle":"fixture_owner"}"#, status: status,
             actions: actions,
             context: #"{"kind":"work_order","id":"00000000-0000-4000-8000-000000000001","label":"Exhaust fabrication"}"#,
             message: "Could you look at the exhaust hangers next week?", messages: 0)
    }

    static let inbox = inboxWithRequest(status: "pending")

    static func inboxWithRequest(status: String) -> String {
        """
        {"viewer":{"context":"self","slots":[]},"as_of":"2026-10-19T09:00:00Z",
         "incoming":[
          \(incomingRequest(status: status)),
          \(item(id: "00000000-0000-4000-8000-00000000c002", direction: "incoming",
                 counterpart: #"{"kind":"user","label":"unnamed party"}"#, status: "accepted",
                 actions: #"["post_contact_message"]"#,
                 context: #"{"kind":"profile","id":"p1","label":null}"#,
                 message: "Do you take K5 wiring jobs?", messages: 3)),
          {"broken":"item"}
         ],
         "outgoing":[
          \(item(id: "00000000-0000-4000-8000-00000000c003", direction: "outgoing",
                 counterpart: #"{"kind":"organization","organization_id":"o1","name":"Fixture Garage"}"#, status: "pending",
                 actions: #"["withdraw_contact_request"]"#,
                 context: #"{"kind":"vehicle","id":"v1","label":"1983 GMC K2500"}"#,
                 message: "Is the truck still for sale?", messages: 0))
         ],
         "limits":{"requests_per_day":10,"requests_sent_last_day":3,"messages_per_thread_per_day":200},
         "delivery":"in_app, and a notice on each phone that asked for one; no e-mail or SMS","contact_fields":"never exposed"}
        """
    }

    static let thread = """
    {"viewer":{"context":"self","slots":[]},"as_of":"2026-10-19T09:00:00Z",
     "request":\(item(id: "00000000-0000-4000-8000-00000000c002", direction: "incoming",
                      counterpart: #"{"kind":"user","profile_id":"p3","handle":"fixture_owner"}"#, status: "accepted",
                      actions: #"["post_contact_message"]"#, context: #"{"kind":"profile","id":"p1","label":null}"#,
                      message: "Do you take K5 wiring jobs?", messages: 2)),
     "messages":[
      {"message_id":"m1","author":{"kind":"user","profile_id":"p3","handle":"fixture_owner"},"body":"Do you have time this month?","created_at":"2026-10-19T08:10:00Z"},
      {"message_id":"m2","author":{"kind":"you"},"body":"Yes, after the 25th.","created_at":"2026-10-19T08:30:00Z"}
     ],
     "can_post":true,"visibility":"the two parties only (and the recipient organization's owners and members)"}
    """

    // MARK: A guest's request to a house this person answers for (concierge_request_item, 2026-12-30)

    static let guestRequestId = "00000000-0000-4000-8000-00000000c010"
    private static let house = #""kind":"organization","organization_id":"00000000-0000-4000-8000-0000000000f1","name":"Fixture House""#
    private static let guestLock = NSLock()
    private static var guestReplies: [String] = []
    static func replyToGuest(_ body: String) { guestLock.withLock { guestReplies.append(body) } }

    private static func guestRequest(_ replies: [String]) -> String {
        """
        {"request_id":"\(guestRequestId)","direction":"incoming","counterpart":{\(house),"label":"Guest"},"recipient_kind":"organization",
         "context":{"kind":"guest_request","id":"\(guestRequestId)","label":"Villa Fixture","subject_kind":"villa"},
         "message":"Is the villa free from 9 to 16 January? We are six.","status":"\(replies.isEmpty ? "pending" : "accepted")",
         "house_status":"\(replies.isEmpty ? "requested" : "connected")","created_at":"2026-12-30T14:00:00Z","responded_at":null,"withdrawn_at":null,
         "thread":{"messages":\(1 + replies.count),"last_message_at":"2026-12-30T14:05:00Z"},
         "actions":\(replies.isEmpty ? #"["respond_contact_request","post_contact_message"]"# : #"["post_contact_message"]"#)}
        """
    }

    /// The Inbox line of that request, and the notice of it on this iPhone (NUKE_FIXTURE_NOTICES).
    static let phoneNotice = PhoneNotice(id: UUID(), request_id: nil, notification_id: UUID(uuidString: "00000000-0000-4000-8000-00000000f001"),
                                         title: "Fixture House: Villa Fixture", body: "Guest request")
    static let guestNotification = """
    [{"id":"00000000-0000-4000-8000-00000000f001","type":"contact_request","notification_type":"guest_request",
      "title":"Fixture House: Villa Fixture","message":"Is the villa free from 9 to 16 January? We are six.",
      "metadata":{"contact_request_id":"\(guestRequestId)"},"is_read":false,"read_at":null,"created_at":"2026-12-30T14:05:00Z"}]
    """

    static var guestInbox: String {
        """
        {"viewer":{"context":"self","slots":[]},"as_of":"2026-12-30T15:00:00Z","incoming":[\(guestRequest(guestLock.withLock { guestReplies }))],"outgoing":[],
         "limits":{"requests_per_day":10,"requests_sent_last_day":0,"messages_per_thread_per_day":200},
         "delivery":"in_app, and a notice on each phone that asked for one; no e-mail or SMS","contact_fields":"never exposed"}
        """
    }

    static var guestThread: String {
        let replies = guestLock.withLock { guestReplies }
        let answers = replies.enumerated().map {
            #",{"message_id":"r\#($0.offset)","author":{"kind":"you"},"body":"\#($0.element)","created_at":"2026-12-30T15:0\#($0.offset):00Z"}"#
        }.joined()
        return """
        {"viewer":{"context":"self","slots":[]},"as_of":"2026-12-30T15:00:00Z","request":\(guestRequest(replies)),
         "messages":[{"message_id":"g1","author":{"kind":"guest","label":"Guest"},"body":"A sea view matters most.","created_at":"2026-12-30T14:05:00Z"},
                     {"message_id":"g2","author":{\(house)},"body":"We are checking with the agency.","created_at":"2026-12-30T14:20:00Z"}\(answers)],
         "can_post":true,"visibility":"the guest and the people who answer for this house"}
        """
    }

    static let sendReceipt = """
    {"request_id":"00000000-0000-4000-8000-00000000c009","status":"pending",
     "recipient":{"kind":"user","profile_id":"\(profileId)","handle":"fixture_tech"},"delivery":"in_app"}
    """
}
#endif
