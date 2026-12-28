import XCTest
@testable import NukeCapture

final class VehicleDiscussionTests: XCTestCase {
    private let vehicle = "00000000-0000-4000-8000-00000000c001"

    private func entry(vehicle: String, source: String, parent: String? = nil, status: String = "active",
                       event: String? = nil, canonical: String? = nil) throws -> ListingDiscussionEntry {
        let eventJSON = event.map { "\"\($0)\"" } ?? "null"
        let canonicalJSON = canonical.map { "{\"id\":\"\($0)\"}" } ?? "null"
        let data = """
        {"id":"00000000-0000-4000-8000-00000000b101","vehicle_id":"\(vehicle)","source_url":"\(source)",
         "posted_at":null,"author_username":null,"comment_text":"text","comment_type":"question","bid_amount":null,
         "auction_event_id":\(eventJSON),"canonical":\(canonicalJSON),
         "vehicles":{"id":"\(parent ?? vehicle)","status":"\(status)","deleted_at":null}}
        """.data(using: .utf8)!
        return try JSONDecoder().decode(ListingDiscussionEntry.self, from: data)
    }

    func testScopeMatchesOnlyTheExactVehicleAndListing() throws {
        let scope = try XCTUnwrap(ListingDiscussionScope(vehicleId: vehicle,
            listingURL: URL(string: "https://bringatrailer.com/listing/fixture/?utm_source=test#comments")))
        XCTAssertTrue(scope.aliases.contains("https://bringatrailer.com/listing/fixture"))
        XCTAssertTrue(scope.aliases.contains("https://www.bringatrailer.com/listing/fixture/"))
        XCTAssertTrue(scope.aliases.allSatisfy { !$0.contains("utm_source") && !$0.contains("#") })
        XCTAssertTrue(scope.contains(try entry(vehicle: vehicle, source: "https://bringatrailer.com/listing/fixture/")))
        XCTAssertFalse(scope.contains(try entry(vehicle: vehicle, source: "https://bringatrailer.com/listing/other/")))
        XCTAssertFalse(scope.contains(try entry(vehicle: vehicle, source: "https://bringatrailer.com/listing/fixture/", status: "deleted")))
        XCTAssertFalse(scope.contains(try entry(vehicle: "00000000-0000-4000-8000-00000000c002",
                                                 source: "https://bringatrailer.com/listing/fixture/")))
        XCTAssertFalse(scope.contains(try entry(vehicle: vehicle, source: "https://bringatrailer.com/listing/fixture/",
                                                 parent: "00000000-0000-4000-8000-00000000c002")))
        let event = "00000000-0000-4000-8000-00000000a001"
        XCTAssertTrue(scope.contains(try entry(vehicle: vehicle, source: "https://bringatrailer.com/listing/fixture/",
                                                event: event, canonical: event)))
        XCTAssertFalse(scope.contains(try entry(vehicle: vehicle, source: "https://bringatrailer.com/listing/fixture/", event: event)))
        XCTAssertFalse(scope.contains(try entry(vehicle: vehicle, source: "https://bringatrailer.com/listing/fixture/",
                                                 event: event, canonical: "00000000-0000-4000-8000-00000000a002")))
        XCTAssertNil(ListingDiscussionScope(vehicleId: vehicle, listingURL: URL(string: "https://user@bringatrailer.com/listing/fixture/")))
        XCTAssertNil(ListingDiscussionScope(vehicleId: vehicle, listingURL: URL(string: "javascript:alert(1)")))
    }

    func testSeparateAuctionNeedsTheSharedListingAndTheSameClosingClock() throws {
        let listing = "https://bringatrailer.com/listing/fixture"
        let card = try XCTUnwrap(ListingDiscussionScope(vehicleId: vehicle, listingURL: URL(string: listing)))
        let parent = UUID()
        let event = UUID()
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let end = now.addingTimeInterval(3600)
        func lot(_ owner: UUID? = nil, source: String = "bat", outcome: String = "live", url: String? = nil)
            -> CardLotEngagement.DiscussionAuction {
            .init(id: event, vehicle_id: owner ?? parent, source_url: url ?? listing,
                  source: source, outcome: outcome, auction_end_date: end.formatted(.iso8601))
        }
        func match(_ lot: CardLotEngagement.DiscussionAuction?) -> ListingAuctionMatch? {
            ListingAuctionMatch(lot, for: card, end: end, now: now)
        }
        let receipt = try XCTUnwrap(match(lot()))
        XCTAssertEqual(receipt.event, event)
        XCTAssertEqual(receipt.scope.vehicleId, parent)
        XCTAssertNotEqual(receipt.scope.vehicleId, card.vehicleId)
        XCTAssertNil(match(nil))
        XCTAssertNil(match(lot(card.vehicleId)))
        XCTAssertNil(match(lot(source: "other")))
        XCTAssertNil(match(lot(outcome: "sold")))
        XCTAssertNil(match(lot(url: listing + "-2")))
        XCTAssertNil(ListingAuctionMatch(lot(), for: card, end: nil, now: now))
        XCTAssertNil(ListingAuctionMatch(lot(), for: card, end: now, now: now))
        XCTAssertNil(ListingAuctionMatch(lot(), for: card, end: end.addingTimeInterval(60), now: now))
        for alias in ["http://bringatrailer.com/listing/fixture/",
                      "https://www.bringatrailer.com/listing/fixture?source=card#comment-1"] {
            let other = try XCTUnwrap(ListingDiscussionScope(vehicleId: vehicle, listingURL: URL(string: alias)))
            XCTAssertEqual(ListingAuctionMatch(lot(), for: other, end: end, now: now)?.event, event)
        }
        let response = """
        {"vehicle_id":"\(vehicle)","questions":2,"discussion_auction":{
           "id":"\(event)","vehicle_id":"\(parent)","source_url":"\(listing)","source":"bat",
           "outcome":"live","auction_end_date":"\(end.formatted(.iso8601))"}}
        """
        let row = try JSONDecoder().decode(CardLotEngagement.self, from: Data(response.utf8))
        XCTAssertEqual(row.questions, 2)
        XCTAssertEqual(match(row.discussionAuction)?.event, event)
        let missingFields = try entry(vehicle: parent.uuidString, source: listing,
                                      event: event.uuidString, canonical: event.uuidString)
        XCTAssertFalse(receipt.contains(missingFields))
        func comment(_ parentID: UUID, url: String, status: String = "active") throws -> ListingDiscussionEntry {
            let body = """
            {"id":"\(UUID().uuidString)","vehicle_id":"\(parent.uuidString)","source_url":"\(listing)/",
             "auction_event_id":"\(event.uuidString)","vehicles":{"id":"\(parent.uuidString)","status":"\(status)"},
             "canonical":{"id":"\(event.uuidString)","vehicle_id":"\(parentID.uuidString)","source_url":"\(url)"}}
            """
            return try JSONDecoder().decode(ListingDiscussionEntry.self, from: Data(body.utf8))
        }
        let accepted = try comment(parent, url: listing)
        XCTAssertTrue(receipt.contains(accepted))
        XCTAssertFalse(card.contains(accepted))
        XCTAssertFalse(receipt.contains(try comment(card.vehicleId, url: listing)))
        XCTAssertFalse(receipt.contains(try comment(parent, url: listing + "-2")))
        XCTAssertFalse(receipt.contains(try comment(parent, url: listing, status: "rejected")))
    }

    func testOnlyAnExplicitCommentReceiptConfirmsPosting() throws {
        func reply(_ json: String) throws -> DiscussionPostReply {
            try JSONDecoder().decode(DiscussionPostReply.self, from: Data(json.utf8))
        }
        XCTAssertTrue(try reply(#"{"ok":true,"kind":"comment","comment_id":"00000000-0000-4000-8000-00000000b202"}"#).confirmed)
        XCTAssertFalse(try reply(#"{"ok":false,"error":"not_authorized"}"#).confirmed)
        XCTAssertFalse(try reply(#"{"ok":true,"kind":"comment"}"#).confirmed)
        XCTAssertFalse(try reply(#"{"ok":true,"kind":"follow","comment_id":"00000000-0000-4000-8000-00000000b202"}"#).confirmed)
    }

    @MainActor func testDraftsAreScopedToBothVehicleAndViewer() {
        let other = "00000000-0000-4000-8000-00000000c002"
        DiscussionDrafts.save("first draft", vehicle: vehicle, viewer: "person-a")
        XCTAssertEqual(DiscussionDrafts.read(vehicle: vehicle, viewer: "person-a"), "first draft")
        XCTAssertEqual(DiscussionDrafts.read(vehicle: vehicle, viewer: "person-b"), "")
        XCTAssertEqual(DiscussionDrafts.read(vehicle: other, viewer: "person-a"), "")
        DiscussionDrafts.save("", vehicle: vehicle, viewer: "person-a")
        XCTAssertEqual(DiscussionDrafts.read(vehicle: vehicle, viewer: "person-a"), "")
    }
}
