// LiveListingReader.swift — loads the signed-in account's listing_exports and joins
// each URL / external id to public auction_events, vehicles, vehicle_pulse, and
// vehicle_events. No writes. A failed event/vehicle read leaves that export without
// a live card rather than inventing a state.

import Foundation
import Supabase

enum LiveListingReader {
    /// Statuses the Work tab and the Live now join will load. `active` is the
    /// listing_exports live state; `live` is accepted if a row ever carries it.
    static let exportStatuses = ["prepared", "submitted", "active", "live"]

    static func load(account: String? = SupabaseService.currentUserId) async -> JobLoad<[LiveListing]> {
        guard let account else {
            return .refused(JobRefusal(reader: "listing_exports", kind: .signInNeeded,
                title: "Sign in to see this", detail: "Live listings belong to the signed-in account."))
        }
        do {
            let exports = try await loadExports(account: account)
            guard SupabaseService.currentUserId == account else { throw CancellationError() }
            guard !exports.isEmpty else { return .loaded([]) }
            let sources = try await loadSources(exports: exports)
            guard SupabaseService.currentUserId == account else { throw CancellationError() }
            return .loaded(LiveListingResolve.listings(from: sources))
        } catch is CancellationError {
            return .refused(JobRefusal(reader: "listing_exports", kind: .signInNeeded,
                title: "Account changed", detail: "Return and use the current account."))
        } catch {
            return .refused(JobReaders.refusal("listing_exports", error))
        }
    }

    /// Resolve already-loaded export rows (the Work tab's listing_exports read).
    static func resolve(exports: [ListingSubmission]) async -> [LiveListing] {
        let anchors = exports.map {
            LiveListingSources.Export(id: $0.id.uuidString.lowercased(),
                vehicleId: $0.vehicle_id.uuidString.lowercased(),
                platform: $0.platform, url: $0.external_listing_url,
                externalId: $0.external_listing_id, status: $0.status)
        }
        guard !anchors.isEmpty else { return [] }
        do {
            return LiveListingResolve.listings(from: try await loadSources(exports: anchors))
        } catch {
            NSLog("NukeCapture live listing join failed: %@", String(describing: error))
            return []
        }
    }

    // MARK: Reads

    private static func loadExports(account: String) async throws -> [LiveListingSources.Export] {
        struct Row: Decodable {
            let id: UUID
            let vehicle_id: UUID
            let platform: String
            let external_listing_url: String?
            let external_listing_id: String?
            let status: String
        }
        let rows: [Row] = try await SupabaseService.client.from("listing_exports")
            .select("id,vehicle_id,platform,external_listing_url,external_listing_id,status")
            .eq("user_id", value: account)
            .in("status", values: exportStatuses)
            .limit(50).execute().value
        return rows.map {
            LiveListingSources.Export(id: $0.id.uuidString.lowercased(),
                vehicleId: $0.vehicle_id.uuidString.lowercased(),
                platform: $0.platform, url: $0.external_listing_url,
                externalId: $0.external_listing_id, status: $0.status)
        }
    }

    private static func loadSources(exports: [LiveListingSources.Export]) async throws -> LiveListingSources {
        let urlList = Array(Set(exports.flatMap { LiveListingURL.variants($0.url) }))
        let externalIds = Array(Set(exports.compactMap { id in
            NukeDisplay.text(id.externalId)
        }))
        async let events = loadEvents(urls: urlList, externalIds: externalIds)
        async let vehicles = loadVehicles(urls: urlList)
        let eventRows = try await events
        let vehicleRows = try await vehicles
        let ids = Array(Set(
            exports.map(\.vehicleId) + eventRows.compactMap(\.vehicleId) + vehicleRows.map(\.id)
        ))
        async let pulses = loadPulses(ids: ids)
        async let vehicleEvents = loadVehicleEvents(urls: urlList, ids: ids)
        async let comments = loadComments(eventIds: eventRows.map(\.id), urls: urlList)
        async let inMarket = loadInMarket(vehicleIds: exports.map(\.vehicleId))
        async let answers = loadCommentAnswers(eventIds: eventRows.filter { LiveListingResolve.liveOutcomes.contains(($0.outcome ?? "").lowercased()) }.map(\.id))
        return LiveListingSources(
            exports: exports,
            events: eventRows,
            vehicles: vehicleRows,
            pulses: (try? await pulses) ?? [],
            vehicleEvents: (try? await vehicleEvents) ?? [],
            comments: (try? await comments) ?? [],
            inMarketBuyers: (try? await inMarket) ?? [:],
            commentAnswers: await answers
        )
    }

    private struct EventRow: Decodable {
        let id: UUID
        let vehicle_id: UUID?
        let source_url: String?
        let canonical_listing_url: String?
        let source_listing_id: String?
        let outcome: String?
        let high_bid: Double?
        let comments_count: Int?
        let page_views: Int?
        let watchers: Int?
        let auction_end_date: String?
        let scraped_at: String?
        let updated_at: String?
    }

    private static func loadEvents(urls: [String], externalIds: [String]) async throws -> [LiveListingSources.Event] {
        var byId: [String: LiveListingSources.Event] = [:]
        if !urls.isEmpty {
            let rows: [EventRow] = try await SupabaseService.client.from("auction_events")
                .select("id,vehicle_id,source_url,canonical_listing_url,source_listing_id,outcome,high_bid,comments_count,page_views,watchers,auction_end_date,scraped_at,updated_at")
                .in("canonical_listing_url", values: urls)
                .limit(50).execute().value
            merge(rows, into: &byId)
            let more: [EventRow] = try await SupabaseService.client.from("auction_events")
                .select("id,vehicle_id,source_url,canonical_listing_url,source_listing_id,outcome,high_bid,comments_count,page_views,watchers,auction_end_date,scraped_at,updated_at")
                .in("source_url", values: urls)
                .limit(50).execute().value
            merge(more, into: &byId)
        }
        if !externalIds.isEmpty {
            let rows: [EventRow] = try await SupabaseService.client.from("auction_events")
                .select("id,vehicle_id,source_url,canonical_listing_url,source_listing_id,outcome,high_bid,comments_count,page_views,watchers,auction_end_date,scraped_at,updated_at")
                .in("source_listing_id", values: externalIds)
                .limit(50).execute().value
            merge(rows, into: &byId)
        }
        return Array(byId.values)
    }

    private static func merge(_ rows: [EventRow], into byId: inout [String: LiveListingSources.Event]) {
        for row in rows {
            let id = row.id.uuidString.lowercased()
            byId[id] = LiveListingSources.Event(
                id: id, vehicleId: row.vehicle_id?.uuidString.lowercased(),
                sourceURL: row.source_url, canonicalURL: row.canonical_listing_url,
                sourceListingId: row.source_listing_id, outcome: row.outcome,
                highBid: row.high_bid, commentsCount: row.comments_count,
                endsAt: row.auction_end_date, updatedAt: row.updated_at,
                pageViews: row.page_views, watchers: row.watchers, scrapedAt: row.scraped_at)
        }
    }

    private struct VehicleRow: Decodable {
        let id: UUID
        let listing_url: String?
        let bat_auction_url: String?
        let auction_status: String?
        let sale_status: String?
        let high_bid: Double?
        let comment_count: Int?
        let bat_comments: Int?
        let bat_views: Int?
        let bat_watchers: Int?
        let auction_end_date: String?
        let updated_at: String?
    }

    private static func loadVehicles(urls: [String]) async throws -> [LiveListingSources.Vehicle] {
        guard !urls.isEmpty else { return [] }
        var byId: [String: LiveListingSources.Vehicle] = [:]
        let listed: [VehicleRow] = try await SupabaseService.client.from("vehicles")
            .select("id,listing_url,bat_auction_url,auction_status,sale_status,high_bid,comment_count,bat_comments,bat_views,bat_watchers,auction_end_date,updated_at")
            .in("listing_url", values: urls)
            .is("deleted_at", value: nil)
            .limit(50).execute().value
        let bat: [VehicleRow] = try await SupabaseService.client.from("vehicles")
            .select("id,listing_url,bat_auction_url,auction_status,sale_status,high_bid,comment_count,bat_comments,bat_views,bat_watchers,auction_end_date,updated_at")
            .in("bat_auction_url", values: urls)
            .is("deleted_at", value: nil)
            .limit(50).execute().value
        for row in listed + bat {
            let id = row.id.uuidString.lowercased()
            byId[id] = LiveListingSources.Vehicle(
                id: id, listingURL: row.listing_url, batAuctionURL: row.bat_auction_url,
                auctionStatus: row.auction_status, saleStatus: row.sale_status,
                highBid: row.high_bid, commentCount: row.comment_count, batComments: row.bat_comments,
                endsAt: row.auction_end_date, updatedAt: row.updated_at,
                batViews: row.bat_views, batWatchers: row.bat_watchers)
        }
        return Array(byId.values)
    }

    private struct PulseRow: Decodable {
        let vehicle_id: UUID
        let is_live: Bool
        let live_bid: Double?
        let headline_amount: Double?
        let ends_at: String?
        let updated_at: String?
    }

    private static func loadPulses(ids: [String]) async throws -> [LiveListingSources.Pulse] {
        guard !ids.isEmpty else { return [] }
        let rows: [PulseRow] = try await SupabaseService.client.from("vehicle_pulse")
            .select("vehicle_id,is_live,live_bid,headline_amount,ends_at,updated_at")
            .in("vehicle_id", values: ids)
            .limit(50).execute().value
        return rows.map {
            LiveListingSources.Pulse(vehicleId: $0.vehicle_id.uuidString.lowercased(),
                isLive: $0.is_live, liveBid: $0.live_bid, headlineAmount: $0.headline_amount,
                endsAt: $0.ends_at, updatedAt: $0.updated_at)
        }
    }

    private struct VehicleEventRow: Decodable {
        let id: UUID
        let vehicle_id: UUID?
        let source_url: String?
        let event_type: String?
        let event_status: String?
        let current_price: Double?
        let high_bid: Double?
        let comment_count: Int?
        let ended_at: String?
        let updated_at: String?
    }

    private static func loadVehicleEvents(urls: [String], ids: [String]) async throws -> [LiveListingSources.VehicleEvent] {
        var byId: [String: LiveListingSources.VehicleEvent] = [:]
        if !urls.isEmpty {
            let rows: [VehicleEventRow] = try await SupabaseService.client.from("vehicle_events")
                .select("id,vehicle_id,source_url,event_type,event_status,current_price,high_bid,comment_count,ended_at,updated_at")
                .in("source_url", values: urls)
                .eq("event_type", value: "auction")
                .limit(50).execute().value
            merge(rows, into: &byId)
        }
        if !ids.isEmpty {
            let rows: [VehicleEventRow] = try await SupabaseService.client.from("vehicle_events")
                .select("id,vehicle_id,source_url,event_type,event_status,current_price,high_bid,comment_count,ended_at,updated_at")
                .in("vehicle_id", values: ids)
                .eq("event_type", value: "auction")
                .limit(50).execute().value
            merge(rows, into: &byId)
        }
        return Array(byId.values)
    }

    private static func merge(_ rows: [VehicleEventRow], into byId: inout [String: LiveListingSources.VehicleEvent]) {
        for row in rows {
            let id = row.id.uuidString.lowercased()
            byId[id] = LiveListingSources.VehicleEvent(
                id: id, vehicleId: row.vehicle_id?.uuidString.lowercased(),
                sourceURL: row.source_url, eventType: row.event_type, eventStatus: row.event_status,
                currentPrice: row.current_price, highBid: row.high_bid, commentCount: row.comment_count,
                endsAt: row.ended_at, updatedAt: row.updated_at)
        }
    }

    private struct CommentRow: Decodable {
        let id: UUID
        let auction_event_id: UUID?
        let source_url: String?
        let author_username: String?
        let comment_text: String?
        let comment_type: String?
        let bid_amount: Double?
        let posted_at: String?
    }

    /// Owner-only comment drafts per live event. The RPC refuses non-owners; failures leave the list empty.
    private static func loadCommentAnswers(eventIds: [String]) async -> [String: [CommentsToAnswer.Item]] {
        var out: [String: [CommentsToAnswer.Item]] = [:]
        for id in Array(Set(eventIds.map { $0.lowercased() })) {
            let items = await CommentsToAnswer.load(auctionEventId: id)
            if !items.isEmpty { out[id] = items }
        }
        return out
    }

    /// Owner-only similar-lot matcher. A failure leaves the list empty so the live card still loads.
    private static func loadInMarket(vehicleIds: [String]) async -> [String: [InMarketBuyers.Row]] {
        guard Config.enableAuctionPeople else { return [:] }
        struct Params: Encodable {
            let p_vehicle_id: String
            let p_limit: Int
        }
        var out: [String: [InMarketBuyers.Row]] = [:]
        for id in Array(Set(vehicleIds)) {
            do {
                let rows: [InMarketBuyers.Row] = try await SupabaseService.client
                    .rpc("in_market_buyers_v1", params: Params(p_vehicle_id: id, p_limit: 25))
                    .execute().value
                if !rows.isEmpty { out[id.lowercased()] = rows }
            } catch {
                NSLog("NukeCapture in_market_buyers_v1 failed: %@", String(describing: error))
            }
        }
        return out
    }

    /// Read for the possible buyers only.
    private static func loadComments(eventIds: [String], urls: [String]) async throws -> [PossibleBuyers.Comment] {
        guard Config.enableAuctionPeople else { return [] }
        var byId: [String: PossibleBuyers.Comment] = [:]
        func absorb(_ rows: [CommentRow]) {
            for row in rows {
                let id = row.id.uuidString.lowercased()
                byId[id] = PossibleBuyers.Comment(
                    id: id,
                    auctionEventId: row.auction_event_id?.uuidString.lowercased(),
                    sourceURL: row.source_url,
                    author: row.author_username,
                    text: row.comment_text,
                    type: row.comment_type,
                    bidAmount: row.bid_amount,
                    postedAt: row.posted_at)
            }
        }
        if !eventIds.isEmpty {
            let rows: [CommentRow] = try await SupabaseService.client.from("auction_comments")
                .select("id,auction_event_id,source_url,author_username,comment_text,comment_type,bid_amount,posted_at")
                .in("auction_event_id", values: eventIds)
                .limit(500).execute().value
            absorb(rows)
        }
        if !urls.isEmpty {
            let rows: [CommentRow] = try await SupabaseService.client.from("auction_comments")
                .select("id,auction_event_id,source_url,author_username,comment_text,comment_type,bid_amount,posted_at")
                .in("source_url", values: urls)
                .limit(500).execute().value
            absorb(rows)
        }
        return Array(byId.values)
    }
}

extension Array where Element == LiveListing {
    func byGarageVehicle() -> [String: LiveListing] {
        Dictionary(map { ($0.garageVehicleId.lowercased(), $0) }, uniquingKeysWith: { first, _ in first })
    }

    func byExport() -> [String: LiveListing] {
        Dictionary(map { ($0.exportId.lowercased(), $0) }, uniquingKeysWith: { first, _ in first })
    }
}
