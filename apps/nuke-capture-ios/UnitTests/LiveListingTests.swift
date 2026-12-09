import XCTest
@testable import NukeCapture

final class LiveListingTests: XCTestCase {
    // The live 1973 Firebird Trans Am-style lot as stored on 2026-12-01.
    private let exportId = "99ec961f-e3d0-4e18-a65e-01d6047580b6"
    private let garageId = "20d21fb0-4651-4469-a0ba-e751309a1e54"
    private let liveId = "25e1e6dc-f19c-48a5-9d7d-ef07c04f20bc"
    private let eventId = "20f5a874-7ab5-465d-80b3-8fdc5bbf8e0b"
    private let vehicleEventId = "fade4a22-20a2-4cf8-822c-16ffb49966d1"
    private let exportURL = "https://bringatrailer.com/listing/1973-pontiac-firebird-26/"
    private let storedURL = "https://bringatrailer.com/listing/1973-pontiac-firebird-26"
    /// Before the Trans Am's close (2026-12-07 19:44 UTC), so the Dec 1 fixtures are still live.
    private let beforeEnd = ProfileClock.date("2026-12-01T18:00:00Z")!
    /// After the close.
    private let afterEnd = ProfileClock.date("2026-12-09T13:00:00Z")!

    private func export() -> LiveListingSources.Export {
        .init(id: exportId, vehicleId: garageId, platform: "bat", url: exportURL,
              externalId: "126086136", status: "submitted")
    }

    /// The ingest vehicle and event as they stood after the first scrape: bid on the
    /// vehicle row, null on the event, comment_count 0, stale 64/5 viewer counts not passed in.
    private func todaySources(comments: Int? = 0, eventBid: Double? = nil, pulse: LiveListingSources.Pulse? = nil)
                            -> LiveListingSources {
        LiveListingSources(
            exports: [export()],
            events: [.init(id: eventId, vehicleId: liveId, sourceURL: storedURL, canonicalURL: storedURL,
                           sourceListingId: nil, outcome: "live", highBid: eventBid, commentsCount: nil,
                           endsAt: "2026-12-07T19:44:00+00:00", updatedAt: "2026-11-30T23:24:26.619Z")],
            vehicles: [.init(id: liveId, listingURL: storedURL, batAuctionURL: storedURL,
                             auctionStatus: "active", saleStatus: "auction_live", highBid: 20_000,
                             commentCount: nil, batComments: nil, endsAt: "2026-12-07T19:44:00.000Z",
                             updatedAt: "2026-12-01T01:47:13.069515+00:00")],
            pulses: pulse.map { [$0] } ?? [],
            vehicleEvents: [.init(id: vehicleEventId, vehicleId: liveId, sourceURL: storedURL,
                                  eventType: "auction", eventStatus: "active", currentPrice: 20_000,
                                  highBid: nil, commentCount: comments, endsAt: "2026-12-07T19:44:00+00:00",
                                  updatedAt: "2026-12-01T01:46:54.921Z")]
        )
    }

    func testCanonicalURLDropsTrailingSlashAndQuery() {
        XCTAssertEqual(LiveListingURL.canonical(exportURL), storedURL)
        XCTAssertEqual(LiveListingURL.canonical(storedURL + "?utm=1#comments"), storedURL)
        XCTAssertEqual(LiveListingURL.variants(exportURL), [storedURL, storedURL + "/"])
        XCTAssertNil(LiveListingURL.canonical("javascript:alert(1)"))
        XCTAssertNil(LiveListingURL.canonical("http://bringatrailer.com/listing/x"))
    }

    func testTodaysFirebirdJoinsExportURLToTheUnlinkedLiveRow() throws {
        let listing = try XCTUnwrap(LiveListingResolve.listings(from: todaySources(), now: beforeEnd).first)
        XCTAssertEqual(listing.garageVehicleId, garageId)
        XCTAssertEqual(listing.liveVehicleId, liveId)
        XCTAssertEqual(listing.auctionEventId, eventId)
        XCTAssertEqual(listing.platform, "bat")
        XCTAssertEqual(listing.sourceLabel, "Bring a Trailer")
        XCTAssertTrue(listing.isLive)
        XCTAssertEqual(listing.bid, 20_000)
        XCTAssertEqual(listing.bidAsOf, ProfileClock.date("2026-12-01T01:47:13.069515+00:00"),
                       "the bid is taken from vehicles.high_bid, so the as-of is that row's clock")
        XCTAssertEqual(listing.endsAt, ProfileClock.date("2026-12-07T19:44:00+00:00"))
        XCTAssertNil(listing.commentCount, "a stored 0 or a missing count is unknown, never shown as 0")
        XCTAssertEqual(listing.evidence.map(\.table), ["listing_exports", "auction_events", "vehicles", "vehicle_events"])
        XCTAssertEqual(listing.listingURL?.absoluteString, storedURL)
    }

    func testStaleZeroCommentsAndMissingEventBidStayUnknown() {
        XCTAssertNil(LiveListingResolve.comments(event: todaySources().events[0],
                                                 vehicle: todaySources().vehicles[0],
                                                 vehicleEvent: todaySources().vehicleEvents[0]))
        XCTAssertNil(LiveListingResolve.commentsLine(0))
        XCTAssertNil(LiveListingResolve.commentsLine(nil))
        XCTAssertEqual(LiveListingResolve.commentsLine(7), "7 comments")
        XCTAssertEqual(VehicleLiveBanner.bid(nil), "unknown")
        XCTAssertEqual(VehicleLiveBanner.bid(20_000), NukeDisplay.money(20_000))
    }

    func testKnownCommentCountIsShownAndPulseBidWins() throws {
        var sources = todaySources()
        let event = LiveListingSources.Event(id: eventId, vehicleId: liveId, sourceURL: storedURL,
            canonicalURL: storedURL, sourceListingId: "126086136", outcome: "live", highBid: nil,
            commentsCount: 7, endsAt: "2026-12-07T19:44:00+00:00", updatedAt: "2026-12-01T11:04:51Z")
        sources.events = [event]
        let pulse = LiveListingSources.Pulse(vehicleId: liveId, isLive: true, liveBid: 21_000,
            headlineAmount: 21_000, endsAt: "2026-12-07T19:44:00+00:00",
            updatedAt: "2026-12-01T14:10:00Z")
        sources.pulses = [pulse]
        let listing = try XCTUnwrap(LiveListingResolve.listing(for: export(), in: sources, now: beforeEnd))
        XCTAssertEqual(listing.bid, 21_000)
        XCTAssertEqual(listing.bidAsOf, ProfileClock.date("2026-12-01T14:10:00Z"))
        XCTAssertEqual(listing.commentCount, 7)
        XCTAssertTrue(listing.evidence.map(\.table).contains("vehicle_pulse"))
    }

    func testDraftPendingApprovalBecomesLiveWhenTheAuctionIsLive() throws {
        let data = try JSONSerialization.data(withJSONObject: [[
            "id": exportId, "user_id": "0b9f107a-d124-49de-9ded-94698f63c1c4",
            "vehicle_id": garageId, "platform": "bat",
            "title": "Your 1973 Pontiac Firebird was accepted by BaT!",
            "status": "submitted",
            "metadata": ["stage": "draft_pending_approval", "stage_since": "2026-11-03T21:44:33Z"],
            "external_listing_url": exportURL, "external_listing_id": "126086136",
            "updated_at": "2026-11-06T16:53:47Z"
        ]])
        let live = try XCTUnwrap(LiveListingResolve.listings(from: todaySources(), now: beforeEnd).first)
        let page = try ListingSubmissionPage.decode(data, account: "0b9f107a-d124-49de-9ded-94698f63c1c4",
                                                    total: 1, live: [live])
        let row = try XCTUnwrap(page.rows.first)
        XCTAssertEqual(row.stageLabel, "Draft awaiting seller approval")
        XCTAssertEqual(row.displayStage(isLive: page.live(for: row)?.isLive == true), "Live")
        XCTAssertEqual(page.live(for: row)?.garageVehicleId, garageId)
    }

    func testUpcomingEventWithoutALiveRowIsNotACard() {
        let sources = LiveListingSources(
            exports: [export()],
            events: [.init(id: "643d822f-ac67-4f2f-b754-f8be2bb2a021", vehicleId: garageId,
                           sourceURL: nil, canonicalURL: nil, sourceListingId: nil,
                           outcome: "upcoming", highBid: nil, commentsCount: 0,
                           endsAt: nil, updatedAt: "2026-11-03T20:23:52Z")],
            vehicles: [], pulses: [], vehicleEvents: [])
        XCTAssertTrue(LiveListingResolve.listings(from: sources, now: beforeEnd).isEmpty)
    }

    func testExternalIdJoinsWhenTheStoredURLDiffersOnlyBySlash() throws {
        var sources = todaySources()
        sources.exports = [.init(id: exportId, vehicleId: garageId, platform: "bat",
                                 url: nil, externalId: "126086136", status: "submitted")]
        let event = sources.events[0]
        sources.events = [.init(id: event.id, vehicleId: event.vehicleId, sourceURL: event.sourceURL,
                                canonicalURL: event.canonicalURL, sourceListingId: "126086136",
                                outcome: event.outcome, highBid: event.highBid, commentsCount: event.commentsCount,
                                endsAt: event.endsAt, updatedAt: event.updatedAt)]
        let listing = try XCTUnwrap(LiveListingResolve.listings(from: sources, now: beforeEnd).first)
        XCTAssertEqual(listing.auctionEventId, eventId)
        XCTAssertEqual(listing.bid, 20_000)
    }

    func testAuctionEventEndBeatsATruncatedPulseEnd() throws {
        var sources = todaySources()
        sources.pulses = [.init(vehicleId: liveId, isLive: true, liveBid: 28_000,
                                headlineAmount: 28_000, endsAt: "2026-12-07T00:00:00Z",
                                updatedAt: "2026-12-01T17:45:12Z")]
        sources.events[0] = .init(id: eventId, vehicleId: garageId, sourceURL: storedURL,
                                  canonicalURL: storedURL, sourceListingId: "126086136",
                                  outcome: "live", highBid: 28_000, commentsCount: 19,
                                  endsAt: "2026-12-07T19:44:00+00:00",
                                  updatedAt: "2026-12-01T17:42:48Z",
                                  pageViews: 3_313, watchers: 974,
                                  scrapedAt: "2026-12-01T17:42:46Z")
        let listing = try XCTUnwrap(LiveListingResolve.listings(from: sources, now: beforeEnd).first)
        XCTAssertEqual(listing.endsAt, ProfileClock.date("2026-12-07T19:44:00+00:00"))
        XCTAssertNotEqual(listing.endsAt, ProfileClock.date("2026-12-07T00:00:00Z"))
        XCTAssertEqual(listing.commentCount, 19)
        XCTAssertEqual(listing.viewCount, 3_313)
        XCTAssertEqual(listing.watcherCount, 974)
        XCTAssertEqual(LiveListingResolve.activityLine(listing),
                       [LiveListingResolve.commentsLine(19), LiveListingResolve.viewsLine(3_313),
                        LiveListingResolve.watchersLine(974)].compactMap { $0 }.joined(separator: " · "))
        XCTAssertEqual(listing.countsAsOf, ProfileClock.date("2026-12-01T17:42:46Z"))
        // asOf is the later of bid and counts clocks; the pulse bid update is later than scrapedAt.
        XCTAssertEqual(listing.asOf, ProfileClock.date("2026-12-01T17:45:12Z"))
        XCTAssertEqual(listing.bidAsOf, listing.asOf)
    }

    func testZeroViewsAndWatchersStayUnknown() {
        var sources = todaySources()
        let event = sources.events[0]
        sources.events = [.init(id: event.id, vehicleId: event.vehicleId, sourceURL: event.sourceURL,
                                canonicalURL: event.canonicalURL, sourceListingId: event.sourceListingId,
                                outcome: event.outcome, highBid: event.highBid, commentsCount: 0,
                                endsAt: event.endsAt, updatedAt: event.updatedAt,
                                pageViews: 0, watchers: 0, scrapedAt: event.scrapedAt)]
        let listing = LiveListingResolve.listings(from: sources, now: beforeEnd).first
        XCTAssertNil(listing?.viewCount)
        XCTAssertNil(listing?.watcherCount)
        XCTAssertNil(listing?.commentCount)
        XCTAssertNil(listing.flatMap { LiveListingResolve.activityLine($0) })
    }

    /// The Trans Am as stored after close: pulse still is_live at $28,000 (updated Dec 1), the event says
    /// reserve_not_met, the export is still active. It is not live, so no Live now card and no buyer lists.
    private func endedSources(outcome: String?) -> LiveListingSources {
        var sources = todaySources()
        sources.exports = [.init(id: exportId, vehicleId: garageId, platform: "bat", url: exportURL,
                                 externalId: "126086136", status: "active")]
        sources.events[0] = .init(id: eventId, vehicleId: liveId, sourceURL: storedURL, canonicalURL: storedURL,
                                  sourceListingId: "126086136", outcome: outcome, highBid: 32_513,
                                  commentsCount: 70, endsAt: "2026-12-07T19:44:00+00:00",
                                  updatedAt: "2026-12-08T07:17:46Z")
        sources.pulses = [.init(vehicleId: liveId, isLive: true, liveBid: 28_000, headlineAmount: 28_000,
                                endsAt: "2026-12-07T19:44:00+00:00", updatedAt: "2026-12-01T17:49:19Z")]
        return sources
    }

    func testTerminalOutcomeHidesAStaleLivePulse() {
        XCTAssertTrue(LiveListingResolve.listings(from: endedSources(outcome: "reserve_not_met"), now: beforeEnd).isEmpty,
                      "reserve_not_met is terminal even before the end clock")
        XCTAssertTrue(LiveListingResolve.listings(from: endedSources(outcome: "sold"), now: beforeEnd).isEmpty)
    }

    func testPassedEndTimeHidesAStaleLivePulse() {
        XCTAssertTrue(LiveListingResolve.listings(from: endedSources(outcome: "live"), now: afterEnd).isEmpty,
                      "the end time has passed, so the lot is not live whatever the pulse says")
        XCTAssertEqual(LiveListingResolve.listings(from: endedSources(outcome: "live"), now: beforeEnd).count, 1,
                       "before the end, a live outcome with a live pulse is still live")
    }
}
