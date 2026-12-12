// LiveListing.swift — a garage vehicle's live auction, joined from the owner's
// listing_exports URL or external id to a live auction_events / vehicles row
// (or vehicle_pulse when that row exists).
//
// The garage vehicle and the ingested lot can be different rows (the 1973 Firebird
// split). The card always opens the garage vehicle. A comment, view, or watcher
// count of 0 is treated as unknown. When a positive count is known it is shown
// with an as-of clock. The countdown prefers auction_events.auction_end_date over
// a possibly date-truncated vehicle_pulse.ends_at.

import Foundation

struct LiveEvidence: Equatable, Hashable {
    let table: String
    let id: String

    var label: String {
        let short = id.split(separator: "-").first.map(String.init) ?? id
        return "\(table) \(short)"
    }
}

struct LiveListing: Equatable, Identifiable {
    let exportId: String
    let garageVehicleId: String
    /// The vehicle row that carries the live event; may differ from the garage vehicle.
    let liveVehicleId: String?
    let auctionEventId: String?
    let platform: String
    let listingURL: URL?
    let isLive: Bool
    let bid: Double?
    let bidAsOf: Date?
    let endsAt: Date?
    let commentCount: Int?
    let viewCount: Int?
    let watcherCount: Int?
    /// Clock for the comments / views / watchers figures, when any of them is known.
    let countsAsOf: Date?
    /// Owner-only possible buyers from possible_buyers_v1. Empty for visitors.
    let possibleBuyers: [PossibleBuyers.Row]
    /// Owner-only in-market matches from in_market_buyers_v1. Empty for visitors or on RPC failure.
    let inMarketBuyers: [InMarketBuyers.Row]
    let evidence: [LiveEvidence]
    /// Owner-only questions with evidence-cited drafts from lot_comment_answer_drafts_v1. Empty for visitors.
    var commentAnswers: [CommentsToAnswer.Item] = []

    var id: String { exportId }

    var sourceLabel: String {
        switch platform {
        case "bat": return "Bring a Trailer"
        case "carsandbids": return "Cars & Bids"
        case "ebay": return "eBay"
        default: return platform
        }
    }

    var sourceMarkLabel: String { platform }

    /// Single as-of for facts shown on the card (bid and/or counts).
    var asOf: Date? {
        [bidAsOf, countsAsOf].compactMap { $0 }.max()
    }
}

enum LiveListingURL {
    /// https host + path, no trailing slash, no userinfo. Query and fragment are dropped
    /// so a tracking suffix does not miss the stored row.
    static func canonical(_ raw: String?) -> String? {
        guard let raw, let url = URL(string: raw),
              url.scheme?.lowercased() == "https",
              let host = url.host, !host.isEmpty,
              url.user == nil, url.password == nil else { return nil }
        var path = url.path
        while path.count > 1, path.hasSuffix("/") { path.removeLast() }
        return "https://\(host.lowercased())\(path)"
    }

    /// The canonical form and the trailing-slash form, for exact-match queries.
    static func variants(_ raw: String?) -> [String] {
        guard let canonical = canonical(raw) else { return [] }
        return [canonical, canonical + "/"]
    }
}

/// The facts a join needs, already decoded. Pure so unit tests can replay today's lot.
struct LiveListingSources: Equatable {
    struct Export: Equatable {
        let id: String
        let vehicleId: String
        let platform: String
        let url: String?
        let externalId: String?
        let status: String
    }
    struct Event: Equatable {
        let id: String
        let vehicleId: String?
        let sourceURL: String?
        let canonicalURL: String?
        let sourceListingId: String?
        let outcome: String?
        let highBid: Double?
        let commentsCount: Int?
        let endsAt: String?
        let updatedAt: String?
        var pageViews: Int? = nil
        var watchers: Int? = nil
        var scrapedAt: String? = nil
    }
    struct Vehicle: Equatable {
        let id: String
        let listingURL: String?
        let batAuctionURL: String?
        let auctionStatus: String?
        let saleStatus: String?
        let highBid: Double?
        let commentCount: Int?
        let batComments: Int?
        let endsAt: String?
        let updatedAt: String?
        var batViews: Int? = nil
        var batWatchers: Int? = nil
    }
    struct Pulse: Equatable {
        let vehicleId: String
        let isLive: Bool
        let liveBid: Double?
        let headlineAmount: Double?
        let endsAt: String?
        let updatedAt: String?
    }
    struct VehicleEvent: Equatable {
        let id: String
        let vehicleId: String?
        let sourceURL: String?
        let eventType: String?
        let eventStatus: String?
        let currentPrice: Double?
        let highBid: Double?
        let commentCount: Int?
        let endsAt: String?
        let updatedAt: String?
    }

    var exports: [Export]
    var events: [Event]
    var vehicles: [Vehicle]
    var pulses: [Pulse]
    var vehicleEvents: [VehicleEvent]
    var comments: [PossibleBuyers.Comment] = []
    /// Garage vehicle id -> in_market_buyers_v1 rows. Empty when the RPC is unavailable.
    var inMarketBuyers: [String: [InMarketBuyers.Row]] = [:]
    /// auction_events id -> lot_comment_answer_drafts_v1 items. Empty unless the reader owns the vehicle.
    var commentAnswers: [String: [CommentsToAnswer.Item]] = [:]
}

enum LiveListingResolve {
    static let liveOutcomes: Set<String> = ["live", "active"]
    static let liveVehicleStatus: Set<String> = ["active", "auction_live"]
    /// auction_events outcomes that close a lot. Once the lot carries one, no other source
    /// (a stale pulse, an un-updated vehicles row) may show it live.
    static let terminalOutcomes: Set<String> = ["sold", "reserve_not_met", "no_sale", "bid_to", "cancelled", "relisted"]
    /// A lot this long past its stored end is closed even if a derived row still says live.
    /// BaT soft close extends in 2-minute steps and auction_events.auction_end_date follows it.
    static let closeGraceSeconds: TimeInterval = 15 * 60

    /// One live listing per export that actually has a live auction for its URL or external id.
    static func listings(from sources: LiveListingSources, now: Date = Date()) -> [LiveListing] {
        sources.exports.compactMap { listing(for: $0, in: sources, now: now) }
    }

    static func listing(for export: LiveListingSources.Export, in sources: LiveListingSources,
                        now: Date = Date()) -> LiveListing? {
        let urls = Set(LiveListingURL.variants(export.url))
        let external = export.externalId?.trimmingCharacters(in: .whitespacesAndNewlines)
        let events = sources.events.filter { event in
            matches(urls: urls, eventURL: event.sourceURL)
                || matches(urls: urls, eventURL: event.canonicalURL)
                || (external?.isEmpty == false && event.sourceListingId == external)
        }
        let liveVehicles = sources.vehicles.filter { vehicle in
            matches(urls: urls, eventURL: vehicle.listingURL)
                || matches(urls: urls, eventURL: vehicle.batAuctionURL)
                || events.contains(where: { $0.vehicleId == vehicle.id })
        }
        let vehicleIds = Set(liveVehicles.map(\.id) + events.compactMap(\.vehicleId))
        let pulses = sources.pulses.filter { vehicleIds.contains($0.vehicleId) || $0.vehicleId == export.vehicleId }
        let vehicleEvents = sources.vehicleEvents.filter { row in
            matches(urls: urls, eventURL: row.sourceURL)
                || (row.vehicleId.map(vehicleIds.contains) ?? false)
        }

        let pulse = pulses.first(where: \.isLive) ?? pulses.first
        let event = preferredEvent(events)
        let vehicle = preferredVehicle(liveVehicles, event: event)
        let vehicleEvent = preferredVehicleEvent(vehicleEvents)

        // auction_events.auction_end_date first — pulse.endsAt has been truncated to a date.
        let endsAt = date(event?.endsAt) ?? date(vehicle?.endsAt) ?? date(vehicleEvent?.endsAt) ?? date(pulse?.endsAt)
        // The lot's own outcome row closes it; derived rows (pulse, vehicles) can lag the close.
        let closed = events.contains { terminalOutcomes.contains(normalize($0.outcome)) }
            || endsAt.map { $0 < now.addingTimeInterval(-closeGraceSeconds) } == true
        let isLive = !closed && ((pulse?.isLive == true)
            || event.map { liveOutcomes.contains(normalize($0.outcome)) } == true
            || vehicle.map { liveOutcomes.contains(normalize($0.auctionStatus))
                || liveVehicleStatus.contains(normalize($0.saleStatus)) } == true
            || (vehicleEvent.map { $0.eventType == "auction" && liveOutcomes.contains(normalize($0.eventStatus)) } == true))
        guard isLive else { return nil }

        let bidPick = bid(pulse: pulse, vehicle: vehicle, vehicleEvent: vehicleEvent, event: event)

        var evidence: [LiveEvidence] = [LiveEvidence(table: "listing_exports", id: export.id)]
        if let event { evidence.append(LiveEvidence(table: "auction_events", id: event.id)) }
        if let vehicle { evidence.append(LiveEvidence(table: "vehicles", id: vehicle.id)) }
        if let pulse { evidence.append(LiveEvidence(table: "vehicle_pulse", id: pulse.vehicleId)) }
        if let vehicleEvent { evidence.append(LiveEvidence(table: "vehicle_events", id: vehicleEvent.id)) }

        return LiveListing(
            exportId: export.id,
            garageVehicleId: export.vehicleId,
            liveVehicleId: vehicle?.id ?? event?.vehicleId ?? pulse?.vehicleId,
            auctionEventId: event?.id,
            platform: export.platform,
            listingURL: LiveListingURL.canonical(export.url).flatMap(URL.init(string:)),
            isLive: true,
            bid: bidPick?.amount,
            bidAsOf: bidPick?.asOf,
            endsAt: endsAt,
            commentCount: comments(event: event, vehicle: vehicle, vehicleEvent: vehicleEvent),
            viewCount: views(event: event, vehicle: vehicle),
            watcherCount: watchers(event: event, vehicle: vehicle),
            countsAsOf: countsAsOf(event: event, vehicle: vehicle),
            possibleBuyers: PossibleBuyers.rows(
                comments: sources.comments,
                auctionEventId: event?.id,
                sourceURLs: Set(LiveListingURL.variants(export.url) + LiveListingURL.variants(event?.sourceURL))),
            inMarketBuyers: sources.inMarketBuyers[export.vehicleId] ?? [],
            evidence: unique(evidence),
            commentAnswers: event.flatMap { sources.commentAnswers[$0.id.lowercased()] } ?? []
        )
    }

    // MARK: Picks

    /// pulse live bid, then the vehicle high bid, then a vehicle_events price, then the event high bid.
    /// A missing or non-positive amount stays unknown.
    static func bid(pulse: LiveListingSources.Pulse?, vehicle: LiveListingSources.Vehicle?,
                    vehicleEvent: LiveListingSources.VehicleEvent?, event: LiveListingSources.Event?)
                    -> (amount: Double, asOf: Date?)? {
        if let pulse, pulse.isLive,
           let amount = positive(pulse.liveBid ?? pulse.headlineAmount) {
            return (amount, date(pulse.updatedAt))
        }
        if let amount = positive(vehicle?.highBid) {
            return (amount, date(vehicle?.updatedAt))
        }
        if let amount = positive(vehicleEvent?.currentPrice) ?? positive(vehicleEvent?.highBid) {
            return (amount, date(vehicleEvent?.updatedAt))
        }
        if let amount = positive(event?.highBid) {
            return (amount, date(event?.updatedAt))
        }
        return nil
    }

    /// Only a positive stored count is shown. Zero and null are both unknown.
    static func comments(event: LiveListingSources.Event?, vehicle: LiveListingSources.Vehicle?,
                         vehicleEvent: LiveListingSources.VehicleEvent?) -> Int? {
        if let n = event?.commentsCount, n > 0 { return n }
        if let n = vehicle?.commentCount, n > 0 { return n }
        if let n = vehicle?.batComments, n > 0 { return n }
        if let n = vehicleEvent?.commentCount, n > 0 { return n }
        return nil
    }

    static func commentsLine(_ count: Int?) -> String? {
        guard let count, count > 0 else { return nil }
        return NukeDisplay.count(count, "comment")
    }

    /// Comments, views and watchers on one line so each fact appears once.
    static func activityLine(_ listing: LiveListing) -> String? {
        let parts = [commentsLine(listing.commentCount), viewsLine(listing.viewCount),
                     watchersLine(listing.watcherCount)].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    static func viewsLine(_ count: Int?) -> String? {
        guard let count, count > 0 else { return nil }
        return NukeDisplay.count(count, "view")
    }

    static func watchersLine(_ count: Int?) -> String? {
        guard let count, count > 0 else { return nil }
        return NukeDisplay.count(count, "watcher")
    }

    static func views(event: LiveListingSources.Event?, vehicle: LiveListingSources.Vehicle?) -> Int? {
        if let n = event?.pageViews, n > 0 { return n }
        if let n = vehicle?.batViews, n > 0 { return n }
        return nil
    }

    static func watchers(event: LiveListingSources.Event?, vehicle: LiveListingSources.Vehicle?) -> Int? {
        if let n = event?.watchers, n > 0 { return n }
        if let n = vehicle?.batWatchers, n > 0 { return n }
        return nil
    }

    static func countsAsOf(event: LiveListingSources.Event?, vehicle: LiveListingSources.Vehicle?) -> Date? {
        let hasCount = comments(event: event, vehicle: vehicle, vehicleEvent: nil) != nil
            || views(event: event, vehicle: vehicle) != nil
            || watchers(event: event, vehicle: vehicle) != nil
        guard hasCount else { return nil }
        return date(event?.scrapedAt) ?? date(event?.updatedAt) ?? date(vehicle?.updatedAt)
    }

    static func evidenceLine(_ evidence: [LiveEvidence]) -> String? {
        let labels = evidence.map(\.label)
        guard !labels.isEmpty else { return nil }
        return "Evidence · " + labels.joined(separator: " · ")
    }

    // MARK: Private

    private static func matches(urls: Set<String>, eventURL: String?) -> Bool {
        if let canonical = LiveListingURL.canonical(eventURL),
           urls.contains(canonical) || urls.contains(canonical + "/") { return true }
        return false
    }

    private static func preferredEvent(_ events: [LiveListingSources.Event]) -> LiveListingSources.Event? {
        events.first { liveOutcomes.contains(normalize($0.outcome)) } ?? events.first
    }

    private static func preferredVehicle(_ vehicles: [LiveListingSources.Vehicle],
                                         event: LiveListingSources.Event?) -> LiveListingSources.Vehicle? {
        if let id = event?.vehicleId, let match = vehicles.first(where: { $0.id == id }) { return match }
        return vehicles.first { liveOutcomes.contains(normalize($0.auctionStatus))
            || liveVehicleStatus.contains(normalize($0.saleStatus)) } ?? vehicles.first
    }

    private static func preferredVehicleEvent(_ rows: [LiveListingSources.VehicleEvent]) -> LiveListingSources.VehicleEvent? {
        rows.first { $0.eventType == "auction" && liveOutcomes.contains(normalize($0.eventStatus)) } ?? rows.first
    }

    private static func positive(_ value: Double?) -> Double? {
        guard let value, value > 0, value.isFinite else { return nil }
        return value
    }

    private static func normalize(_ raw: String?) -> String {
        raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
    }

    private static func date(_ iso: String?) -> Date? { ProfileClock.date(iso) }

    private static func unique(_ evidence: [LiveEvidence]) -> [LiveEvidence] {
        var seen = Set<LiveEvidence>()
        return evidence.filter { seen.insert($0).inserted }
    }
}
