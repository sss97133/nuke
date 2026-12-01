// MoneyConfirmationsTests.swift — Work → "Money to confirm": the reader's shape decodes, and each row says
// the amount, who · when and the proposed job once, in plain words.

import XCTest
@testable import NukeCapture

final class MoneyConfirmationsTests: XCTestCase {
    private let body = """
    {"rows":[{"id":"30000000-0000-0000-0000-000000000003","source":"gmail","kind":"payment_received","direction":"inbound_claim",
      "amount_cents":12500,"currency":"USD","counterparty":"Example Customer","vehicle_text":null,
      "received_at":"2026-11-03T00:00:00+00:00","observed_at":"2026-11-03T00:05:00+00:00","confidence":0.75,"reasons":["source_claim_unverified"],
      "evidence":{"sender":"customer@example.com","subject":"Payment received","excerpt":"Payment $125.00","thread_id":null,
        "attachments":["receipt.pdf"],"classifier_version":"work-money-v1"},
      "proposals":[{"work_order_id":"10000000-0000-0000-0000-000000000001","vehicle_id":null,"title":"Synthetic job A",
        "vehicle_label":"1967 Synthetic Coupe","status":"in_progress","confidence":0.7,"reasons":["counterparty_text","vehicle_text"]}]},
     {"id":"30000000-0000-0000-0000-000000000002","source":"gmail","kind":"deposit","amount_cents":null,"currency":null,
      "counterparty":null,"received_at":"2026-11-02T00:00:00+00:00","evidence":{},"proposals":[]}],
     "total":2,"read_at":"2026-12-01T12:00:00+00:00"}
    """

    func testPendingPageDecodes() throws {
        let page = try JobReaders.decode(MoneyPendingPage.self, from: Data(body.utf8))
        XCTAssertEqual(page.total, 2)
        XCTAssertEqual(page.rows.count, 2)
        XCTAssertEqual(page.rows[0].amountCents, 12500)
        XCTAssertEqual(page.rows[0].evidence.attachments, ["receipt.pdf"])
        XCTAssertEqual(page.rows[0].proposals.first?.headline, "Synthetic job A")
        XCTAssertNil(page.rows[1].amountCents)
        XCTAssertTrue(page.rows[1].proposals.isEmpty)
    }

    func testRowCopySaysEachThingOnce() throws {
        let page = try JobReaders.decode(MoneyPendingPage.self, from: Data(body.utf8))
        XCTAssertTrue(WorkMoneyCopy.amount(page.rows[0]).contains("125"))
        XCTAssertEqual(WorkMoneyCopy.amount(page.rows[1]), "Amount not stated")
        XCTAssertEqual(WorkMoneyCopy.proposal(page.rows[0]), "For Synthetic job A")
        XCTAssertEqual(WorkMoneyCopy.proposal(page.rows[1]), "No open job matches yet")
        XCTAssertTrue(WorkMoneyCopy.subline(page.rows[0]).hasPrefix("Example Customer · "))
        XCTAssertEqual(WorkMoneyCopy.subline(MoneyItem(id: "x", kind: "deposit")), "Deposit")
        XCTAssertEqual(WorkMoneyCopy.reasons(["counterparty_text", "unknown_code"]), "Names the customer")
    }

    func testSeveralProposalsAreCountedNotPicked() {
        let item = MoneyItem(id: "x", kind: "payment_received",
                             proposals: [MoneyProposal(workOrderId: "a", title: "A"), MoneyProposal(workOrderId: "b", title: "B")])
        XCTAssertEqual(WorkMoneyCopy.proposal(item), "2 possible jobs")
    }
}
