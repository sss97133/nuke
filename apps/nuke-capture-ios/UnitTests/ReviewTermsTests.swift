import Foundation
import XCTest
@testable import NukeCapture

final class ReviewTermsTests: XCTestCase {
    private func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
        try JSONDecoder().decode(type, from: Data(json.utf8))
    }

    @MainActor
    func testOneSkippedDayInAPartialReadOnlySubtractsThatSessionAndKeepsTheTotalInReview() throws {
        let queue = try decode(SignatureQueue.self, JobFixtures.signatureQueue)
        let first = try XCTUnwrap(queue.items.first)
        let owner = UUID().uuidString
        let key = "workDays.skipped.v1." + owner.lowercased()
        defer { UserDefaults.standard.removeObject(forKey: key) }
        WorkDaySkips.shared.set(true, id: first.refId.uppercased(), for: owner)
        WorkDaySkips.shared.set(true, id: "absent", for: owner)
        let ids = WorkDaySkips.shared.ids(for: owner.lowercased())
        let contents = ReviewContents(queue, inbox: .loading, skipping: ids)
        XCTAssertEqual(contents.skipped, [first])
        XCTAssertEqual(contents.days.count, 1)
        XCTAssertNil(contents.countLabel, "the Inbox preview must not imply all six are on this phone")
        XCTAssertEqual(contents.available, 1)
        XCTAssertEqual(contents.total, 6)
        WorkDaySkips.shared.set(false, id: first.refId, for: owner)
        let restored = ReviewContents(queue, inbox: .loading, skipping: WorkDaySkips.shared.ids(for: owner))
        XCTAssertEqual(restored.available, 2)
        XCTAssertEqual(restored.total, 7)
        XCTAssertTrue(restored.skipped.isEmpty)
        WorkDaySkips.shared.set(true, id: first.refId, for: owner)
        XCTAssertTrue(WorkDaySkips.shared.ids(for: "elsewhere").isEmpty)
    }

    func testSkippedIDsDoNotRemoveADifferentKindWithTheSameID() throws {
        let queue = try decode(SignatureQueue.self, ReviewFixtures.queue())
        let contents = ReviewContents(queue, inbox: .loading, skipping: Set(queue.items.map(\.refId)))
        XCTAssertEqual(contents.decisions, queue.items)
        XCTAssertEqual(contents.total, 3)
        XCTAssertTrue(contents.skipped.isEmpty)
    }

    func testMoveAContactOnlyWhenTheSameRequestIsActionableInMessages() throws {
        let queue = try decode(SignatureQueue.self, ReviewFixtures.queue())
        let inbox = try decode(ContactInbox.self, ContactFixtures.inbox)
        let contents = ReviewContents(queue, inbox: .loaded(inbox))
        XCTAssertEqual(contents.countLabel, "2 items")
        XCTAssertEqual(contents.moved, 1)
        XCTAssertEqual(contents.decisions.map(\.kind), ["quote_to_accept", "offer_to_accept"])
        XCTAssertEqual(contents.decisions.map(\.reviewTitle), ["Review quote", "Review offer"])
        XCTAssertEqual(contents.first?.reviewDate, "Oct 19, 2026")
        XCTAssertEqual(contents.first?.contextSummary, "Version 2")
        XCTAssertEqual(contents.decisions.last?.contextSummary, "Spot blend on the driver door")
        XCTAssertEqual(ReviewContents(queue, inbox: .loading).total, 3)
        let missing = ContactFixtures.inbox.replacingOccurrences(of: ReviewFixtures.requestID, with: "different")
        XCTAssertEqual(ReviewContents(queue, inbox: .loaded(try decode(ContactInbox.self, missing))).total, 3)
        let closed = ContactFixtures.inbox.replacingOccurrences(of: "pending", with: "declined")
        XCTAssertEqual(ReviewContents(queue, inbox: .loaded(try decode(ContactInbox.self, closed))).total, 3)
        let thread = try decode(ContactThread.self, ReviewFixtures.thread)
        let item = try XCTUnwrap(thread.request)
        XCTAssertTrue(item.allowsReply(to: ReviewFixtures.requestID))
        XCTAssertFalse(item.allowsReply(to: "someone-else"))
        XCTAssertFalse(inbox.outgoing.contains { $0.allowsReply(to: $0.requestId) })
    }

    func testOnlyTheCurrentQuoteForThisJobAndVersionCanOpenConfirmation() throws {
        let queue = try decode(SignatureQueue.self, ReviewFixtures.queue())
        let item = try XCTUnwrap(queue.items.first)
        let terms = try decode(JobQuotes.self, JobFixtures.quotesForCustomer)
        guard case .quote(let quote, _) = ReviewTerms.resolve(item, quotes: terms) else {
            return XCTFail("Expected current terms")
        }
        XCTAssertEqual(quote.quoteId, item.refId)
        for changed in [
            ReviewFixtures.queue(previousVersion: true),
            ReviewFixtures.queue().replacingOccurrences(of: JobFixtures.workOrderId, with: "other"),
            ReviewFixtures.queue().replacingOccurrences(of: "quote_to_accept", with: "change_order_to_accept"),
            ReviewFixtures.queue().replacingOccurrences(of: "accept_work_order_quote", with: "unknown")
        ] {
            let replaced = try XCTUnwrap(decode(SignatureQueue.self, changed).items.first)
            XCTAssertNil(ReviewTerms.resolve(replaced, quotes: terms))
        }
        XCTAssertNil(ReviewTerms.resolve(item, quotes: try decode(JobQuotes.self, JobFixtures.quotesAcceptedForVisitor)))
    }

    func testOfferMustStillIncludeTheSameCoSigners() throws {
        let queue = try decode(SignatureQueue.self, ReviewFixtures.queue())
        let item = try XCTUnwrap(queue.items.first { $0.kind == "offer_to_accept" })
        let offers = try decode(WorkOrderOffers.self, CosignFixtures.offers(customer: true))
        guard case .offer(let offer, _, _) = ReviewTerms.resolve(item, offers: offers) else {
            return XCTFail("Expected co-signed terms")
        }
        XCTAssertEqual(offer.acceptHash, CosignFixtures.termsHash)
        let otherJob = CosignFixtures.offers(customer: true)
            .replacingOccurrences(of: CosignFixtures.workOrderId, with: "00000000-0000-4000-8000-00000000bbbb")
        XCTAssertNil(ReviewTerms.resolve(item, offers: try decode(WorkOrderOffers.self, otherJob)))
        let old = ReviewFixtures.queue().replacingOccurrences(of: CosignFixtures.termsHash, with: CosignFixtures.offerHash)
        let replaced = try XCTUnwrap(decode(SignatureQueue.self, old).items.first { $0.kind == "offer_to_accept" })
        XCTAssertNil(ReviewTerms.resolve(replaced, offers: offers))
        XCTAssertNil(ReviewTerms.resolve(item, offers: try decode(WorkOrderOffers.self, CosignFixtures.offers(customer: false))))
    }
}
