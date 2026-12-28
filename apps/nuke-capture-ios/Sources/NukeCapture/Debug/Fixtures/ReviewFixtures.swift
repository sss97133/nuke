#if DEBUG
import Foundation

enum ReviewFixtures {
    static let requestID = "00000000-0000-4000-8000-00000000c001"

    private static let lock = NSLock()
    private static var status = "pending"
    static var requestStatus: String {
        lock.lock()
        defer { lock.unlock() }
        return status
    }

    static func respond(accept: Bool) {
        lock.lock()
        defer { lock.unlock() }
        status = accept ? "accepted" : "declined"
    }

    static func queue(previousVersion: Bool = false) -> String {
        let version = previousVersion ? String(repeating: "ca", count: 32) : JobFixtures.quoteHash
        let contact = """
        ,{"kind":"contact_request","ref_id":"\(requestID)","display_title":"Exhaust fabrication",
          "clock":{"created_at":"2026-10-19T08:00:00Z"},"sign":{"rpc":"respond_contact_request"}}
        """
        let pending = requestStatus == "pending"
        let count = pending ? 3 : 2
        return """
        {"items":[
         {"kind":"quote_to_accept","ref_id":"\(JobFixtures.quoteId)","work_order_id":"\(JobFixtures.workOrderId)",
          "display_title":"Exhaust fabrication","vehicle_label":{"text":"1983 GMC K2500"},
          "clock":{"issued_at":"2026-10-19T08:00:00Z"},"summary":{"version":2,"line_count":4},
          "sign":{"rpc":"accept_work_order_quote","args_hint":{"p_quote_id":"\(JobFixtures.quoteId)","p_quote_hash":"\(version)"}}},
         {"kind":"offer_to_accept","ref_id":"\(CosignFixtures.offerId)","work_order_id":"\(CosignFixtures.workOrderId)",
          "display_title":"Exterior paint","clock":{"offered_at":"2026-10-19T09:00:00Z"},
          "summary":{"requirement_description":"Spot blend on the driver door"},
          "sign":{"rpc":"accept_offer","args_hint":{"p_offer_id":"\(CosignFixtures.offerId)","p_offer_hash":"\(CosignFixtures.termsHash)"}}}\(pending ? contact : "")
        ],"coverage":{"returned":\(count),"total":\(count)}}
        """
    }

    static var thread: String {
        let current = requestStatus
        return """
        {"request":\(ContactFixtures.incomingRequest(status: current)),
         "messages":[],"can_post":\(current == "accepted")}
        """
    }
}
#endif
