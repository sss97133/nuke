// ExploreFeed.swift — Explore's passive landing: one scrolling full-bleed feed of real
// records, no scores. The ordinary feed reads both boards together:
//   • market_pulse_live      → open auction lots (current bid, time left)
//   • classified_ask_board   → live classified asks from every admitted source, first seen in the last 720 h (asking price)
// A bounded classified_ask_finds read follows first render for upcoming cards. The explicit
// private-seller preference uses this reader alone, with its own classified keyset.
// Every card is facts the record carries: photo, identity, the recorded amount and what
// kind of amount it is, the clock, the source. A read that fails or comes back empty
// hides its cards; a failed source is named and can be retried.
// "New" is ledger ingest (vehicles.created_at / vehicle_events.created_at) plus a per-user
// on-device shown set — not auction end time, and not a reshuffle of seen cards (ExploreFeedFreshness).
// The feed pages (ExploreFeedPaging): every open lot is read at once and revealed a page at a time, asks are read
// by offset, and the next page starts six cards before the end. A pull-to-refresh bypasses the live
// board's 30-second cache, re-queries both reads, and paints a larger first page of unseen cards.
// It ends with a plain line only when both are exhausted. The projection board fills in the rails after the cards are up.

import SwiftUI
import UIKit

/// One card in the feed: a live lot or a classified ask. Built only from fields the reads return.
struct ExploreFeedItem: Identifiable, Equatable {
    enum Kind: Equatable { case live, classified }
    let id: String
    let kind: Kind
    let title: String
    let image: String?
    let amount: Double?
    /// What the amount is, said plainly: "Current bid" / "Asking".
    let amountLabel: String
    let endsAt: Date?
    let source: String
    let location: String?
    let facts: String?
    let seen: String?
    let vehicleId: UUID?
    let year: Int?, make: String?, model: String?
    let link: URL?
    /// When the lot was listed (live lots only); the clock door uses it for the auction's length.
    var listedAt: Date? = nil
    /// The listing's own clock for a classified: "posted" (posted_at) or "listed" (listed_at); nil when it has neither.
    var postedAt: Date? = nil
    var postedWord: String? = nil
    /// Only comparable mileage. Keep a qualified reading with its listing.
    var miles: Double? = nil
    var odometerNote: String? = nil
    var priceKind: String? = nil
    /// Where the listing is, rounded to 0.01° by the read (classified rows only).
    var lat: Double? = nil
    var lng: Double? = nil
    /// The row's cohort placement (classified rows only); the buyer's page reads it through ExploreAnalytics.
    var position: AskPosition? = nil
    var askWitnessed: Date? = nil
    var askExpires: Date? = nil
    var lowAskUntil: Date? = nil
    /// Never inferred from the vehicle, seller history, title or another listing.
    var privateEbayAd = false
    var dealerEbayAd = false
    /// When the read that produced this classified card was made (the board's as_of), for the "why" stack.
    var asOf: Date? = nil
    /// A live lot's last record write (the board's updated_at): the bid on the card is no newer than this.
    var recordUpdatedAt: Date? = nil
    /// When Nuke first ingested this listing into the ledger. Live: market_pulse_live.listed_at
    /// (vehicles.created_at). Classified: first_seen_at (vehicle_events.created_at). Not auction end,
    /// and not classified listed_at (least of posted_at and first seen).
    var ingestedAt: Date? = nil
    /// A successful refresh omitted this lot. Its last bid is retained, but its current status is unknown.
    var liveStatusUnavailable = false
    /// The listing's own title, when it differs from the structured headline (classified `title`, live `title`).
    /// Used to read configuration tokens the headline may have dropped.
    var listingTitle: String? = nil
    /// The classified board's condition field, when it is present. Never inferred.
    var condition: String? = nil
    /// The venue lists the lot with no reserve (market_pulse_live no_reserve; live lots only).
    var noReserve = false
    /// The lot's similar-sales band (market_pulse_live band_p10/p50/p90, band_comps); nil when the lot is not priced.
    var band: LiveAuction.Band? = nil
    var qualifiers: [ListingQualifier] = []
    /// The matching offer only. A vehicle-level title can describe another sale.
    var offerTitleStatus: String? = nil
    /// The currency the amount is recorded in. Each live auction carries its own unit.
    var currency = "USD"
    /// The auction house on a lot of the second live read; nil on a Bring a Trailer lot and on every ask.
    var house: String? = nil

    /// Bids on this lot so far, from its own reader. Nil when it didn't record them.
    var bidCount: Int? = nil
    /// The board says nobody has bid yet (LiveAuction.hasNoBids). An empty amount alone doesn't.
    var noBidsYet = false
    /// What a lot nobody has bid on opens at. `amount` stays empty: it isn't a bid.
    var openingPrice: Double? = nil

    var displayedAmount: String {
        if kind == .live, (amount ?? 0) <= 0 {
            guard noBidsYet else { return "Amount unavailable" }
            return openingPrice.map { LiveMoney.text($0, currency: currency) } ?? "No bids yet"
        }
        return LiveMoney.text(amount, currency: currency)
    }

    /// The vehicle id a live lot's finish estimate is keyed by (the card id without its "live:" prefix).
    var lotId: String? {
        kind == .live && id.hasPrefix("live:") ? String(id.dropFirst(5)) : nil
    }

    /// Browse is a picture feed. Keep rejected offers in their original boards.
    /// No gallery substitution: an image from another sale is not this offer's cover.
    var canShowInBrowse: Bool {
        guard let image, let url = URL(string: image, encodingInvalidCharacters: false),
              url.scheme?.lowercased() == "https", let host = url.host, !host.isEmpty,
              url.user == nil, url.password == nil, !url.lastPathComponent.isEmpty, url.path != "/",
              !["html", "htm", "pdf"].contains(url.pathExtension.lowercased()),
              url != link else { return false }

        // A public Nuke vehicle-data path carries its own vehicle key. Reject
        // a conflicting key rather than illustrating one car with another.
        if host == Config.supabaseURL.host,
           let suffix = url.path.components(separatedBy: "/public/vehicle-data/vehicles/").dropFirst().first,
           let key = suffix.split(separator: "/").first.flatMap({ UUID(uuidString: String($0)) }),
           let vehicleId, key != vehicleId {
            // market_pulse_live can resolve a BaT locator to the canonical vehicle in
            // slot 0 while keeping that same lot's locator-owned cover in slot 8.
            guard kind == .live, let link,
                  link.absoluteString.wholeMatch(of: /^https:\/\/bringatrailer[.]com\/listing\/[^\/?#]+\/?/) != nil
            else { return false }
        }

        let name = title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !name.isEmpty, name != "classified listing" else { return false }
        // Both readers can return accessory lots as vehicles. Limit the
        // fallback to explicit subjects; year, price and completeness are
        // not evidence against a project. A car with accessories stays.
        if make?.lowercased() == "parts and automobilia" { return false }
        let heading = (NukeDisplay.text(model) ?? name).lowercased()
        let subject = heading.prefix { $0 != "," }
        let end = [subject.range(of: " w/"), subject.range(of: " with ")]
            .compactMap { $0?.lowerBound }.min() ?? subject.endIndex
        let primary = subject[..<end]
        return !primary.contains("sunglasses") && !primary.hasSuffix("engine cover")
    }

    /// Round-robin merge so neither population buries the other; order inside each
    /// population is kept as its read returned it. Rows without a photo are dropped —
    /// this is the picture feed; the lenses still list them.
    static func interleave(live: [ExploreFeedItem], classified: [ExploreFeedItem]) -> [ExploreFeedItem] {
        let a = live.filter(\.canShowInBrowse)
        let b = classified.filter(\.canShowInBrowse)
        var out: [ExploreFeedItem] = []
        out.reserveCapacity(a.count + b.count)
        var seen = Set<String>()
        for i in 0..<max(a.count, b.count) {
            for item in [i < a.count ? a[i] : nil, i < b.count ? b[i] : nil].compactMap({ $0 })
            where seen.insert(item.id).inserted {
                out.append(item)
            }
        }
        return out
    }

    /// The plain line under the title: where it is and what we know, only parts the record carries.
    var subtitle: String? {
        NukeDisplay.joined([location, facts, seen])
    }

    /// The source's mark as nuke.ag hosts it (the files the web's source board shows), or nil when
    /// none is known for this source, in which case the card keeps the text pill.
    /// One table for the app's source marks (VehicleFirstScreen.sourceMarkURL), shared with the vehicle page.
    var sourceLogoURL: URL? {
        VehicleFirstScreen.sourceMarkURL(label: source)
    }

    /// "Ends in 3d 4h" for a live lot, nil when there is no end time on record.
    func timeLeft(now: Date) -> String? {
        guard let endsAt else { return nil }
        return LiveBoardView.remaining(endsAt, now: now)
    }

    static func from(_ lot: LiveAuction) -> ExploreFeedItem {
        let link = lot.listingUrl.flatMap(URL.init(string:))
        var source: String
        switch ExploreCardDrill.host(link)?.lowercased() {
        case nil, "bringatrailer.com": source = "Bring a Trailer"
        case "carsandbids.com": source = "Cars & Bids"
        case let host?: source = host
        }
        if let name = lot.houseName { source = name }
        var item = ExploreFeedItem(id: "live:" + lot.id, kind: .live, title: lot.headline, image: lot.imageUrl,
                        amount: lot.currentBid, amountLabel: lot.hasNoBids && lot.openingPrice != nil ? "Opens at" : "Current bid", endsAt: lot.endsAtDate,
                        source: source, location: nil, facts: lot.noReserve ? "No reserve" : nil,
                        seen: nil, vehicleId: lot.vehicleUUID, year: lot.year, make: lot.make, model: lot.model,
                        // No listedAt: the board's listed_at is vehicles.created_at (when Nuke first wrote the row), not
                        // when bidding opened, so no "listed" date or auction length is derived from it.
                        link: link,
                        recordUpdatedAt: ProfileClock.date(lot.updatedAt),
                        ingestedAt: lot.listedAtDate,
                        listingTitle: lot.title,
                        noReserve: lot.noReserve,
                        band: lot.band)
        item.house = lot.house
        item.currency = lot.currency
        item.bidCount = lot.bidCount
        item.noBidsYet = lot.hasNoBids
        if lot.hasNoBids { item.openingPrice = lot.openingPrice }
        return item
    }

    static func from(_ row: AskRow) -> ExploreFeedItem {
        ExploreFeedItem(id: "ask:" + row.event_id, kind: .classified, title: row.headline, image: row.image,
                        amount: row.ask > 0 ? row.ask : nil, amountLabel: "Asking", endsAt: nil,
                        source: CapturedListings.sourceName(row.source),
                        location: row.location.flatMap { $0.isEmpty ? nil : $0 },
                        facts: row.listingFacts.isEmpty ? nil : row.listingFacts,
                        seen: ProfileClock.day(row.seen_at).map { "seen \($0)" },
                        vehicleId: row.vehicleUUID, year: row.year, make: row.make, model: row.model,
                        link: row.sourceLink,
                        postedAt: ProfileClock.date(row.posted_at) ?? ProfileClock.date(row.listed_at),
                        postedWord: ProfileClock.date(row.posted_at) != nil ? "posted"
                            : (ProfileClock.date(row.listed_at) != nil ? "listed" : nil),
                        miles: row.odometerNote == nil ? row.miles : nil,
                        odometerNote: row.odometerNote, priceKind: row.priceKind,
                        lat: row.lat, lng: row.lng, position: row.position,
                        askWitnessed: ProfileClock.date(row.witnessed_at), askExpires: ProfileClock.date(row.live_until),
                        lowAskUntil: ProfileClock.date(row.low_ask_until),
                        privateEbayAd: row.privateEbayAd, dealerEbayAd: row.dealerEbayAd,
                        ingestedAt: ProfileClock.date(row.seen_at),
                        listingTitle: row.title,
                        condition: row.condition.flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 },
                        qualifiers: ListingQualifier.read(row),
                        offerTitleStatus: NukeDisplay.text(row.title_status)?.lowercased())
    }
}

/// How the feed pages. Pure, so the rules are unit-tested (ExploreFeedTests).
enum ExploreFeedPaging {
    static let livePage = 40
    static let askPage = 40
    static let tunedAskPage = 100
    static let refreshLivePage = ExploreFeedFreshness.refreshLivePage
    static let refreshAskPage = ExploreFeedFreshness.refreshAskPage
    /// classified_ask_board clamps the starting offset to 5,000.
    static let askOffsetLimit = 5_000
    static let askLimitMessage = "You've reached the browsing limit for classified listings. More may be available; adjust filters or refresh."
    /// The next page starts loading when a card this close to the end appears.
    static let lookahead = 6
    /// Pages read in a row that add no card (all tuned out, hidden or already shown) before the feed waits.
    static let maxEmptyPages = 5

    static func shouldLoadMore(appeared index: Int, count: Int) -> Bool {
        count > 0 && index >= count - lookahead
    }

    /// The ask board returned fewer rows than asked: it has no more.
    static func exhausted(read: Int, asked: Int) -> Bool { read < asked }

    struct AskProgress {
        let nextOffset: Int
        let exhausted: Bool
        let limited: Bool
    }

    static func askProgress(offset: Int, read: Int, asked: Int) -> AskProgress {
        let start = min(max(offset, 0), askOffsetLimit)
        if exhausted(read: read, asked: asked) { return AskProgress(nextOffset: start, exhausted: true, limited: false) }
        if start == askOffsetLimit { return AskProgress(nextOffset: start, exhausted: true, limited: true) }
        let advance = min(max(read, 0), askOffsetLimit - start)
        return AskProgress(nextOffset: start + advance, exhausted: false, limited: false)
    }

    /// How far back the feed reads asks by first sighting. Liveness is the board's rule per source
    /// (classified_ask_sources); this only bounds age. Was 72 h.
    static let askHours = 720

    /// Where the next ask page starts. A board that returns `next` pages by keyset to the end of the population, with no
    /// offset ceiling; one that does not (older board, fixtures) keeps the offset walk and its 5,000 ceiling.
    struct AskKey: Equatable {
        var offset = 0
        var before: AskCursor? = nil
    }

    static func advance(_ key: AskKey, read: Int, asked: Int, next: AskCursor?) -> (key: AskKey, exhausted: Bool, limited: Bool) {
        if exhausted(read: read, asked: asked) { return (key, true, false) }
        if let next { return (AskKey(offset: 0, before: next), false, false) }
        let p = askProgress(offset: key.offset, read: read, asked: asked)
        return (AskKey(offset: p.nextOffset, before: nil), p.exhausted, p.limited)
    }

    static func nextCards(live: [ExploreFeedItem], classified: [ExploreFeedItem], existing: Set<String>,
                          prefs: ExplorePreferences) -> [ExploreFeedItem] {
        ExplorePreferences.apply(ExploreFeedItem.interleave(live: live, classified: classified), prefs)
            .filter { !existing.contains($0.id) }
    }

    /// An omitted lot may have an extension that has not reached the board. Keep it available for a
    /// later refresh, but mark its current status unknown until that source returns it again.
    /// `covers` limits the pass to the lots the read answers for: one house's read says nothing about another's.
    static func reconcileLive(_ items: [ExploreFeedItem], current: [String: ExploreFeedItem],
                              covers: (ExploreFeedItem) -> Bool = { _ in true }) -> [ExploreFeedItem] {
        items.map { item in
            guard item.kind == .live, covers(item) else { return item }
            if let fresh = current[item.id], fresh.canShowInBrowse { return fresh }
            var unavailable = item
            unavailable.liveStatusUnavailable = true
            return unavailable
        }
    }

    static func endLine(tuned: Bool) -> String {
        tuned ? "End of unseen listings matching your tuning, in the order they were added to Nuke. Pull down to refresh."
              : "End of unseen listings, in the order they were added to Nuke. Pull down to refresh."
    }

    static let caughtUpMessage = "You're caught up. Browse only shows vehicles you haven't seen yet, in the order they were added to Nuke. New ones appear here when they're ingested."
}

struct ExploreFeedView: View {
    @EnvironmentObject private var session: SessionStore

    var body: some View {
        // An identity change also replaces pending sheets, pages and on-device interests.
        BrowseFeed(viewer: session.viewerId).id(session.viewerId)
    }
}

private struct BrowseFeed: View {
    @EnvironmentObject private var session: SessionStore
    let viewer: String?
    private var sameViewer: Bool { viewer == session.viewerId && viewer == SupabaseService.currentUserId }
    @AppStorage(ExploreSignalLog.uploadFlagKey) private var useActivity = true
    @Environment(\.scenePhase) private var scenePhase
    @State private var finds = ExploreFinds()
    @State private var findTask: Task<Void, Never>?
    /// The other auction houses' read, joining a feed that is already on screen.
    @State private var houseTask: Task<Void, Never>?
    @State private var housesFailed = false

    @State private var live: [ExploreFeedItem] = []
    @State private var classified: [ExploreFeedItem] = []
    /// The cards as shown: the two reads interleaved, then the person's saved choices applied, then this
    /// session's more / less / hide moves.
    @State private var feed: [ExploreFeedItem] = []
    @State private var prefs = ExplorePreferences.load()
    @State private var loaded = false
    @State private var liveFailure: String?
    @State private var askFailure: String?
    /// The open lots behind live cards, by card id: the bid door hands the lot to the bid reading.
    @State private var lots: [String: LiveAuction] = [:]
    @State private var drill: ExploreCardDrill?
    /// A tap on a photo or title opens the vehicle profile.
    @State private var openVehicle: VehicleHeaderRow?
    @State private var openListing: MarketLotRoute?
    @State private var discussion: ExploreFeedItem?
    /// Browse's explicit filters (kept on the phone) and the sheet that sets them.
    @State private var tuning = ExploreTuning.load(viewer: SupabaseService.currentUserId)
    @State private var showTune = false
    /// Listings from the current load, before local filters, for the filter sheet's live count.
    @State private var rawLoaded: [ExploreFeedItem] = []
    /// The projected-hammer board, read once per feed load; each lot's reading is looked up in it.
    @State private var finish: FinishBoard?
    @State private var estimateClock = ServerClock.now()
    @State private var why: ExploreWhy?
    @State private var openCohort: CohortTarget?
    /// Paging. The live board is one read of every open lot, so its cards are revealed a page at a time; asks are
    /// read a page at a time with the board's offset. A new load (refresh, tuning) starts a new generation and
    /// any page still in flight from the old one is dropped.
    @State private var liveAll: [ExploreFeedItem] = []
    @State private var liveShown = 0
    @State private var askAll: [ExploreFeedItem] = []
    @State private var askShown = 0
    @State private var askKey = ExploreFeedPaging.AskKey()
    /// Asks first seen since this person's last look, counted by the board on a pull-to-refresh.
    @State private var newSince: Int?
    @State private var askExhausted = true
    @State private var askLimited = false
    @State private var impressions = ExploreFeedImpressions.load(userId: SupabaseService.currentUserId)
    @State private var includeShown = false
    @State private var caughtUp = false
    @State private var reloading = false
    @State private var loadingMore = false
    @State private var moreFailure: String?
    @State private var morePaused = false
    @State private var generation = 0
    /// card_cabinets (CardCabinets): the shop's cabinets on the board now. Empty when the read fails or returns nothing,
    /// and then the feed is every card, as before.
    @State private var cabinets: [CardCabinet] = []
    @State private var casesUnavailable = false
    @State private var readingCases = false
    @State private var recoveredCases: [CardCabinet] = []
    /// The cabinet the walk is in (its asks are read with p_cabinet); nil when the feed is not walking cabinets.
    @State private var cabinet: Int?
    /// Use the first ordinary card. A second cabinet can already be preloaded
    /// further down, but the rail must match the first ordinary card.
    private var firstCabinet: Int? {
        feed.first(where: { !finds.inserted.contains($0.id) && cabinetOf[$0.id] != nil })
            .flatMap { cabinetOf[$0.id] }
    }
    /// Each card's cabinet, for the plate over the first card of each.
    @State private var cabinetOf: [String: Int] = [:]
    /// The live board in feed order before the cabinet filter, so the walk can take the next cabinet's lots.
    @State private var liveBoard: [ExploreFeedItem] = []
    /// Where the walk starts, picked on the rail and kept on the phone: the top case until another is picked.
    @AppStorage("explore.cabinet.start") private var cabinetPick = 1
    @Environment(\.exploreChromeHidden) private var chromeHidden
    @Environment(\.exploreTuneRequests) private var tuneRequests
    /// The scroll offset the current direction started from (ExploreChromeScroll).
    @State private var scrollAnchor: CGFloat = 0
    /// When the bars last flipped (system uptime, seconds); they hold for ExploreChromeScroll.settle after it.
    @State private var chromeFlippedAt: TimeInterval = -.infinity
    /// Whether a finger is on the feed (scroll phase .interacting). Only a drag brings the bars back; a scroll moving by
    /// itself (coasting, settling) never does.
    @State private var feedDragging = false
    /// The scroll's visible size with the bars shown (ExploreView's exploreCardBox); held while they roll away so
    /// the cards don't resize mid-scroll. A width change (a rotation or an unfold) brings the bars back and re-reads.
    @State private var viewport: CGSize = .zero
    /// How many cards across (ExploreBrowseGrid): the stored choice, the smallest size a card may be drawn at, the
    /// frames of the cards on screen, and the card a pinch asks to bring back.
    @AppStorage(ExploreBrowseDensity.key) private var browseStored = 1
    @State private var browseFloor = ExploreBrowseFloor.current
    @State private var browseAnchors = ExploreBrowseAnchors()
    @State private var visibleRead: Task<Void, Never>?
    /// The next cards being made ready; a card further on in the feed starts it anew.
    @State private var ahead: Task<Void, Never>?
    @State private var browseJump: ExploreBrowseJump?
    private var browseMax: Int { ExploreBrowseDensity.maxColumns(width: viewport.width, floor: browseFloor) }
    private var browseColumns: Int { ExploreBrowseDensity.columns(stored: browseStored, width: viewport.width, floor: browseFloor) }
    /// The cards that open a cabinet: each starts a grid row, under its cabinet's plate (CardCabinets.opens).
    private var browseBreaks: Set<Int> {
        guard !cabinetOf.isEmpty || !finds.inserted.isEmpty else { return [] }
        return Set(feed.indices.filter { i in
            finds.inserted.contains(feed[i].id) || (i > 0 && finds.inserted.contains(feed[i - 1].id))
                || CardCabinets.opens(i, feed: feed, cabinetOf: cabinetOf) != nil
        })
    }
    /// Suggestions stand alone, including in the pinch grid. Resume the
    /// original cabinet's plate on the very next ordinary card.
    @ViewBuilder private func plate(at index: Int) -> some View {
        if finds.inserted.contains(feed[index].id) {
            ExploreFindPlate(item: feed[index])
        } else if let c = openingCabinet(index),
                  let opened = cabinets.first(where: { $0.cabinet == c }) {
            CardCabinetPlate(cabinet: opened, choices: c == firstCabinet ? cabinets : [],
                             filtered: tuning.isActive, pick: pickCabinet)
        }
    }

    private func openingCabinet(_ index: Int) -> Int? {
        // Keep the underlying cabinet assignment for a restored listing.
        if index > 0, finds.inserted.contains(feed[index - 1].id) { return cabinetOf[feed[index].id] }
        return CardCabinets.opens(index, feed: feed, cabinetOf: cabinetOf)
    }

    /// Everything before the first card, including the case heading and any notices.
    @State private var headerHeight: CGFloat = 0

    private var tuneButton: some View {
        ExploreFilterButton(tuning: tuning, onOpen: { showTune = true })
    }

    private var densityButton: some View {
        ExploreBrowseDensityButton(shown: browseColumns, max: browseMax, columns: $browseStored,
                                   ids: feed.map(\.id), breaks: browseBreaks, anchors: browseAnchors,
                                   jump: $browseJump)
    }

    var body: some View {
        // The filter button sits in Explore's bar beside search; the chips of active filters ride at the top
        // of the scroll, so they roll away with the bars.
        ExploreBrowseScroll(jump: $browseJump, anchors: browseAnchors) { content }
        .task { browseFloor = await ExploreBrowseFloor.load() }
        .toolbar {
            // SwiftUI places the child's trailing items on opposite sides of the
            // parent toolbar search across these releases. Keep Tune beside Search.
            if #available(iOS 27, *) {
                ToolbarItem(placement: .topBarTrailing) { tuneButton }
                ToolbarItem(placement: .topBarTrailing) { densityButton }
            } else {
                ToolbarItem(placement: .topBarTrailing) { densityButton }
                ToolbarItem(placement: .topBarTrailing) { tuneButton }
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { expireSuggestions() }
        }
        .onChange(of: useActivity) { _, enabled in
            if !enabled {
                findTask?.cancel()
                expireSuggestions()
                finds.stopLearning()
            }
        }
        .onChange(of: tuneRequests) { _, _ in showTune = true }
        .sheet(isPresented: $showTune) {
            ExploreTuningSheet(current: tuning, sample: rawLoaded, includeShown: includeShown) { filters, earlier in
                applyTuning(filters, includeEarlier: earlier)
            }
        }
        .sheet(item: $why) { w in
            ExploreWhySheet(why: w, onCohort: showCohort)
        }
        .sheet(item: $discussion) { item in
            if let vehicleId = item.vehicleId {
                VehicleDiscussionSheet(vehicleId: vehicleId.uuidString.lowercased(),
                                       listingURL: item.link, listingSource: item.source,
                                       startWithListing: item.kind == .live,
                                       auctionEnd: item.kind == .live && !item.liveStatusUnavailable ? item.endsAt : nil)
            }
        }
    }

    /// Removable chips for the active filters; nothing while none is on.
    @ViewBuilder private var tuneBar: some View {
        if casesUnavailable {
            Button {
                Task { await retryCases() }
            } label: {
                HStack {
                    Label("Cases unavailable", systemImage: "rectangle.stack")
                        .foregroundStyle(.secondary)
                    Spacer()
                    if readingCases { ProgressView() }
                    else { Text("Retry").fontWeight(.medium).foregroundStyle(Color.accentColor) }
                }
                .font(.subheadline)
                .padding(.horizontal)
                .frame(minHeight: NukeSize.minTap)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(reloading || readingCases)
            .accessibilityIdentifier("browse.cases.retry")
        } else if !recoveredCases.isEmpty {
            CardCabinetPlate(cabinet: nil, choices: recoveredCases, filtered: tuning.isActive, pick: pickCabinet)
        }
        if tuning.isActive || includeShown {
            ExploreFilterBar(tuning: tuning, onOpen: { showTune = true }, onRemove: { chip in
                var next = tuning
                next.removing(chip)
                applyTuning(next)
            }, onRemoveShown: includeShown ? { applyTuning(tuning, includeEarlier: false) } : nil)
        }
    }

    @ViewBuilder private var earlierCards: some View {
        if !includeShown, !impressions.records.isEmpty {
            Button {
                applyTuning(tuning, includeEarlier: true)
            } label: {
                Label("Include cards shown earlier", systemImage: "clock.arrow.circlepath")
                    .font(.subheadline.weight(.medium)).frame(minHeight: NukeSize.minTap)
            }
            .accessibilityIdentifier("browse.earlier")
        }
    }

    private var earlierAuctions: [ExploreFeedItem] {
        guard !includeShown, !liveFailed, !loadingMore, !reloading else { return [] }
        return ExploreFeedFreshness.earlierMatches(rawLoaded, shown: impressions.shownIds,
                                                  tune: tuning, prefs: prefs, now: ServerClock.now())
    }

    private func returnToAuction(_ item: ExploreFeedItem, matches: Int) -> some View {
        Button {
            applyTuning(tuning, includeEarlier: true)
        } label: {
            VStack(alignment: .leading, spacing: NukeSpace.sm) {
                Label("Shown earlier", systemImage: "clock.arrow.circlepath")
                    .font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                BrowseCardPhoto(url: CardArtGate.photoURL(item.image))
                    .aspectRatio(1.6, contentMode: .fit).clipped().accessibilityHidden(true)
                Text(item.title).font(.headline).foregroundStyle(.primary)
                HStack {
                    Text(matches == 1 ? "Show this car" : "Show \(matches) earlier matches")
                    Spacer()
                    Image(systemName: "chevron.right")
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.accentColor)
                .frame(minHeight: NukeSize.minTap)
            }
            .padding(.horizontal, NukeSpace.lg)
            .padding(.vertical, NukeSpace.md)
            .multilineTextAlignment(.leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("browse.earlier")
    }

    @ViewBuilder private var content: some View {
        Group {
            if !loaded {
                // Shimmering cards in the shape of the real ones: the page looks alive while it loads.
                NukeFeedSkeleton(message: "Finding cars for you…")
            } else if feed.isEmpty {
                ScrollView {
                tuneBar
                let earlier = earlierAuctions
                if earlier.isEmpty && !loadingMore && !(liveFailed && askFailed) { earlierCards }
                if let match = earlier.first {
                    returnToAuction(match, matches: earlier.count)
                } else if loadingMore {
                    ProgressView("Looking for more cars…")
                } else if liveFailed && askFailed {
                    NukeEmptyState(icon: "wifi.exclamationmark", title: "We couldn't load cars",
                                   message: "Auctions: \(liveFailure ?? "Read failed.") Classifieds: \(askFailure ?? "Read failed.")",
                                   actionTitle: "Try again") { Task { await load(bypassCache: true) } }
                } else if let missingSource {
                    VStack(spacing: NukeSpace.md) {
                        NukeEmptyState(icon: "wifi.exclamationmark", title: "Some cars couldn't load",
                                       message: "\(missingSource.title) \(missingSource.reason)",
                                       actionTitle: "Try again") { Task { await load(bypassCache: true) } }
                        if askLimited {
                            Text(ExploreFeedPaging.askLimitMessage)
                                .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                        }
                        if let moreFailure {
                            Text("Couldn't load more classified listings. \(moreFailure)")
                                .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                            Button("Retry more") {
                                self.moreFailure = nil
                                Task { await loadMore() }
                            }
                            .buttonStyle(.bordered)
                        } else if hasMore {
                            Button("Search more") { Task { await loadMore() } }
                                .buttonStyle(.bordered)
                        }
                    }
                    .padding(.horizontal, NukeSpace.lg).padding(.bottom, NukeSpace.xl)
                } else if let moreFailure {
                    if morePaused && liveShown < liveAll.count {
                        NukeEmptyState(icon: "magnifyingglass", title: "More auctions to check",
                                       message: "Classified listings couldn't load. \(moreFailure)",
                                       actionTitle: "Search more auctions") { Task { await loadMore() } }
                    } else {
                        NukeEmptyState(icon: "wifi.exclamationmark", title: "Couldn't load more cars",
                                       message: moreFailure,
                                       actionTitle: "Try again") {
                            self.moreFailure = nil
                            Task { await loadMore() }
                        }
                    }
                } else if hasMore {
                    NukeEmptyState(icon: "magnifyingglass", title: "More listings to check",
                                   message: "No cars to show in the pages checked so far.",
                                   actionTitle: "Search more") { Task { await loadMore() } }
                } else if askLimited {
                    NukeEmptyState(icon: "magnifyingglass", title: "Classified browsing limit reached",
                                   message: ExploreFeedPaging.askLimitMessage,
                                   actionTitle: "Adjust filters") { showTune = true }
                } else if tuning.ebayPrivate {
                    NukeEmptyState(icon: "slider.horizontal.3", title: includeShown ? "No private eBay ads match" : "No unseen private eBay ads match",
                                   message: "Only ads marked Private Seller qualify. Pull down to refresh.",
                                   actionTitle: "Remove seller filter") {
                        var next = tuning
                        next.ebayPrivate = false
                        applyTuning(next)
                    }
                } else if tuning.isActive {
                    NukeEmptyState(icon: "slider.horizontal.3", title: includeShown ? "No matches in these listings" : "No unseen matches",
                                   message: "Adjust your filters or pull down to refresh.",
                                   actionTitle: "Clear tuning") { applyTuning(ExploreTuning()) }
                } else if caughtUp {
                    NukeEmptyState(icon: "checkmark.circle", title: "You're caught up",
                                   message: ExploreFeedPaging.caughtUpMessage,
                                   actionTitle: "Refresh") { Task { await load(bypassCache: true) } }
                } else {
                    NukeEmptyState(icon: "photo.on.rectangle.angled", title: "No cars to show yet",
                                   message: "New cars with photos appear here as they're ingested. Check back soon.",
                                   actionTitle: "Refresh") { Task { await load(bypassCache: true) } }
                }
                }
                .refreshable { await refresh() }
            } else {
                ScrollView {
                    VStack(spacing: NukeSpace.sm) {
                        tuneBar
                        if let missingSource {
                            HStack(spacing: NukeSpace.sm) {
                                Image(systemName: "wifi.exclamationmark")
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(missingSource.title).font(.subheadline)
                                    Text(missingSource.reason).font(.caption).foregroundStyle(.secondary)
                                        .accessibilityIdentifier("browse-source-failure-detail")
                                }
                                Spacer(minLength: 0)
                                Button("Retry") { Task { await load(bypassCache: true) } }
                                    .accessibilityLabel("Retry Browse")
                            }
                            .padding(NukeSpace.md)
                            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: NukeRadius.card))
                            .padding(.horizontal, NukeSpace.lg)
                        }
                        if let line = ExploreFeedFreshness.newSinceLine(newSince) {
                            Text(line)
                                .font(.footnote).foregroundStyle(.secondary)
                                .accessibilityIdentifier("browse-new-since")
                        }
                        if browseColumns == 1, !feed.isEmpty { plate(at: 0) }
                    }
                    .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { headerHeight = $0 }
                    LazyVStack(spacing: browseColumns > 1 ? ExploreBrowseDensity.gap : NukeSpace.xl) {
                        if browseColumns > 1 {
                            // Squeezed: more cards on the screen, each the printed card at the cell's width.
                            ExploreBrowseRows(columns: browseColumns, items: feed, breaks: browseBreaks) { idx, item in
                                ExploreBrowseCell(item: item,
                                                  finish: finish?.currentEstimate(for: item, now: estimateClock),
                                                  finishFresh: finish?.fresh == true, onOpen: openProfile)
                                    .exploreBrowseAnchor(item.id, columns: browseColumns, in: browseAnchors)
                                    .onAppear {
                                        readVisibleCards()
                                        if ExploreFeedPaging.shouldLoadMore(appeared: idx, count: feed.count) {
                                            Task { await loadMore() }
                                        }
                                    }
                            } plate: { first in
                                plate(at: first)
                            }
                        } else {
                            ForEach(Array(feed.enumerated()), id: \.element.id) { idx, item in
                                VStack(spacing: NukeSpace.md) {
                                    if idx > 0 { plate(at: idx) }
                                    ExplorePagerCard(item: item, position: idx,
                                                     hasBidReading: !item.liveStatusUnavailable && item.house == nil && lots[item.id] != nil,
                                                     finish: finish?.currentEstimate(for: item, now: estimateClock),
                                                     finishFresh: finish?.fresh == true,
                                                     onDrill: openDrill, onOpenProfile: openProfile,
                                                     onOpenDiscussion: { discussion = $0 }, onChoice: choose,
                                                     onWhy: openWhy, onCohort: { openCohort = $0 })
                                        .exploreBrowseAnchor(item.id, columns: 1, in: browseAnchors)
                                        .onAppear {
                                            readVisibleCards()
                                            prefetch(after: idx)
                                        }
                                }
                            }
                        }
                        pagingFooter
                        if !hasMore && !loadingMore { earlierCards }
                        if !footer.isEmpty {
                            Text(footer)
                                .font(.caption).foregroundStyle(.tertiary)
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, NukeSpace.xl).padding(.bottom, NukeSpace.xl)
                        }
                    }
                    .padding(.top, NukeSpace.sm)
                    .exploreBrowsePinch(columns: $browseStored, shown: browseColumns, max: browseMax,
                                        ids: feed.map(\.id), breaks: browseBreaks, anchors: browseAnchors,
                                        jump: $browseJump)
                }
                .refreshable { await refresh() }
                // The scroll's frame is already the space between the bars (measured on the Duo on its side: 553 pt
                // of a 669 pt window, the 82 pt bar and 34 pt home strip outside it), so it is the box as it stands.
                .onGeometryChange(for: CGSize.self, of: { $0.size }) { size in
                    if size.width != viewport.width, chromeHidden.wrappedValue {
                        // Re-read with the bars shown, so the box is the smaller, stable one.
                        chromeHidden.wrappedValue = false
                        viewport = size
                    } else if !chromeHidden.wrappedValue || size.width != viewport.width {
                        viewport = size
                    }
                }
                .environment(\.exploreCardBox, viewport.height > 0
                             ? CGSize(width: viewport.width - 2 * NukeSpace.lg,
                                      height: viewport.height - headerHeight - NukeSpace.sm - NukeSpace.lg)
                             : nil)
                .onScrollGeometryChange(for: ExploreChromeScroll.Reading.self, of: {
                    ExploreChromeScroll.reading($0)
                }) { old, new in
                    let next = ExploreChromeScroll.read(hidden: chromeHidden.wrappedValue, anchor: scrollAnchor,
                                                        lastFlip: chromeFlippedAt, old: old, new: new,
                                                        now: ProcessInfo.processInfo.systemUptime,
                                                        dragging: feedDragging)
                    scrollAnchor = next.anchor
                    chromeFlippedAt = next.lastFlip
                    if next.hidden != chromeHidden.wrappedValue { chromeHidden.wrappedValue = next.hidden }
                }
                .onScrollPhaseChange { _, phase in feedDragging = phase == .interacting }
                // A change of columns moves the scroll with no finger on it; the bars hold as they are, so the
                // density button stays under the thumb (ExploreChromeScroll.settle).
                .onChange(of: browseJump) { _, jump in
                    if jump != nil { chromeFlippedAt = ProcessInfo.processInfo.systemUptime }
                }
                .sheet(item: $drill) { d in ExploreCardDrillSheet(drill: d, lot: lots[d.item.id]) }
                .navigationDestination(item: $openVehicle) { v in
                    // The same push Explore's other cards make (ExploreView's VehicleHeaderRow destination).
                    VehicleDetailView(vehicleId: v.id.uuidString.lowercased(), embedInNavigationStack: false,
                                      listing: openListing).environment(\.vehicleListingContext, true)
                }
                .navigationDestination(item: $openCohort) { c in
                    // The existing cohort instrument, as ExploreView's CohortTarget destination builds it.
                    CohortTerminalView(make: c.make, model: c.model, year: c.year)
                }
                .onScrollPhaseChange { _, phase in
                    if phase == .idle { readVisibleCards() }
                }
                .onDisappear {
                    visibleRead?.cancel()
                    Task { await ExploreSignalLog.shared.flushIfEnabled() }
                }
            }
        }
        .task { if !loaded { await load() } else { expireSuggestions() } }
        .task(id: generation) { await watchClosing() }
        .task(id: finds.nextCheck) {
            // Recheck the next unseen placement at its own deadline, independent of the auction clock.
            guard let deadline = finds.nextCheck else { return }
            let delay = deadline.timeIntervalSince(ServerClock.now())
            if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
            guard !Task.isCancelled, sameViewer else { return }
            expireSuggestions()
        }
    }

    /// While a card's lot is in its last minutes or just past its recorded end, re-read the board every 20 s so a
    /// soft-close extension (the house resets the clock when a late bid lands) or a new bid reaches the card. The
    /// board itself is rebuilt every 2 minutes, so the card also says how old the bid on record is.
    private func watchClosing() async {
        while !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 20_000_000_000)
            guard !Task.isCancelled, loaded, sameViewer else { continue }
            let now = ServerClock.now()
            if abs(now.timeIntervalSince(estimateClock)) >= 60 {
                estimateClock = now
                if let open = why, open.item.kind == .live, open.estimate != nil,
                   finish?.currentEstimate(for: open.item, now: now) == nil {
                    why = ExploreWhy(item: open.item, estimate: nil, fresh: false)
                }
            }
            guard ExploreClock.needsRefresh(feed, now: now) else { continue }
            // Each house read refreshes its own lots only; a read that fails leaves its lots as they were.
            async let batRead = try? LiveBoard.fetch(maxAge: 15)
            let otherHouses = feed.contains { $0.house != nil }
            async let houseRead = otherHouses ? try? LiveHouses.fetch(maxAge: 15) : nil
            let (bat, houses) = await (batRead, houseRead)
            guard !Task.isCancelled, !reloading, !loadingMore else { continue }
            if let bat { refreshLive(bat.auctions, now: now) { $0.house == nil } }
            if let houses { refreshLive(houses.auctions, now: now) { $0.house != nil } }
        }
    }

    private func refreshLive(_ board: [LiveAuction], now: Date, covers: @escaping (ExploreFeedItem) -> Bool) {
        // Only the lots this feed holds are mapped to cards; the two boards list about 3,000.
        var held = Set((liveAll + live + feed).lazy.filter { $0.kind == .live && covers($0) }.map(\.id))
        for item in [drill?.item, why?.item].compactMap({ $0 }) where item.kind == .live && covers(item) { held.insert(item.id) }
        guard !held.isEmpty else { return }
        var current: [String: ExploreFeedItem] = [:]
        for lot in board {
            let key = "live:" + lot.id
            guard held.contains(key), current[key] == nil else { continue }
            current[key] = ExploreFeedItem.from(lot)
            if lots[key] != nil { lots[key] = lot }
        }
        func reconcile(_ items: [ExploreFeedItem]) -> [ExploreFeedItem] {
            ExploreFeedPaging.reconcileLive(items, current: current, covers: covers)
        }
        liveAll = reconcile(liveAll)
        live = reconcile(live)
        feed = reconcile(feed)
        if let open = drill, covers(open.item), let refreshed = reconcile([open.item]).first {
            drill = ExploreCardDrill(kind: open.kind, item: refreshed)
        }
        if let open = why, open.item.kind == .live, covers(open.item), let refreshed = reconcile([open.item]).first {
            let estimate = finish?.currentEstimate(for: refreshed, now: now)
            why = ExploreWhy(item: refreshed, estimate: estimate, fresh: estimate != nil)
        }
    }

    private var hasMore: Bool {
        liveShown < liveAll.count || askShown < askAll.count || !askExhausted || nextCabinet != nil
    }
    /// The cabinet the walk goes to when this one runs out.
    private var nextCabinet: Int? { cabinet.flatMap { CardCabinets.next(after: $0, in: cabinets) } }
    private var liveFailed: Bool { liveFailure != nil }
    private var askFailed: Bool { askFailure != nil }
    private var moreFailed: Bool { moreFailure != nil }
    private var missingSource: (title: String, reason: String)? {
        if let liveFailure, !askFailed { return ("Auction listings couldn't load.", liveFailure) }
        if let askFailure, !liveFailed { return ("Classified listings couldn't load.", askFailure) }
        return nil
    }

    /// The end of the cards: loading the next page, a retry when it failed, or a plain end.
    @ViewBuilder private var pagingFooter: some View {
        if loadingMore {
            ProgressView().frame(maxWidth: .infinity).padding(.vertical, NukeSpace.lg)
        } else if let moreFailure {
            VStack(spacing: NukeSpace.xs) {
                Text(moreFailure).font(.caption).foregroundStyle(.secondary)
                Button {
                    self.moreFailure = nil
                    Task { await loadMore() }
                } label: {
                    Label("Couldn't load more classified listings. Try again", systemImage: "arrow.clockwise")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: NukeSize.minTap)
                }
                .buttonStyle(.bordered)
                if morePaused && liveShown < liveAll.count {
                    Button("Search more auctions") { Task { await loadMore() } }
                        .frame(maxWidth: .infinity, minHeight: NukeSize.minTap)
                        .buttonStyle(.bordered)
                }
            }
            .padding(.horizontal, NukeSpace.lg)
        } else if morePaused && hasMore {
            Button("Search more") { Task { await loadMore() } }
                .frame(maxWidth: .infinity, minHeight: NukeSize.minTap)
                .buttonStyle(.bordered)
                .padding(.horizontal, NukeSpace.lg)
        } else if !hasMore && askLimited {
            Text(ExploreFeedPaging.askLimitMessage)
                .font(.footnote).foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, NukeSpace.xl).padding(.vertical, NukeSpace.lg)
        } else if !hasMore && !liveFailed && !askFailed {
            Text(includeShown ? "End of these listings. Pull down to refresh."
                 : finds.inserted.isEmpty ? ExploreFeedPaging.endLine(tuned: tuning.isActive)
                 : "End of unseen listings. Pull down to refresh.")
                .font(.footnote).foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, NukeSpace.xl).padding(.vertical, NukeSpace.lg)
        }
    }

    private var footer: String {
        var parts: [String] = []
        if live.contains(where: { $0.house != nil }) {
            parts.append("Bids are each auction house's recorded bids, in that house's currency — not sold prices.")
        } else if !live.isEmpty {
            parts.append("Bids are Bring a Trailer's recorded bids, in US dollars — not sold prices.")
        }
        if housesFailed { parts.append("Other auction houses couldn't load.") }
        if !classified.isEmpty || !finds.inserted.isEmpty { parts.append("An asking price is what the seller listed when we saw it, not a sale.") }
        return parts.joined(separator: " ")
    }

    private func openDrill(_ d: ExploreCardDrill) {
        drill = d
        engaged(d.item, kind: .press)
    }

    /// Retry the missing menu alone. A slow catalog must never replace a car
    /// the person is reading. Only an explicit case choice changes the feed.
    private func retryCases() async {
        guard sameViewer, casesUnavailable, !reloading, !readingCases else { return }
        let gen = generation
        readingCases = true
        defer { readingCases = false }
        guard let choices = try? await CardCabinets.read(hours: ExploreFeedPaging.askHours, budget: .seconds(6)),
              !Task.isCancelled, sameViewer, generation == gen else { return }
        recoveredCases = choices.filter { $0.total > 0 && CardCabinets.walk.contains($0.cabinet) }
        casesUnavailable = false
    }

    /// Remember the chosen starting case on this phone.
    private func pickCabinet(_ c: Int) {
        guard c != firstCabinet else { return }
        let catalog = recoveredCases.isEmpty ? cabinets : recoveredCases
        cabinetPick = c
        Task { await load(choosingFrom: catalog) }
    }

    private func openWhy(_ item: ExploreFeedItem) {
        let estimate = finish?.currentEstimate(for: item)
        why = ExploreWhy(item: item, estimate: estimate, fresh: estimate != nil)
        engaged(item, kind: .press)
    }

    /// The stack's cohort row: close the sheet, then push the cohort page.
    private func showCohort(_ target: CohortTarget) {
        why = nil
        Task {
            try? await Task.sleep(nanoseconds: 350_000_000)
            openCohort = target
        }
    }

    /// A changed filter is kept, reloads the reads and is logged by name (never by value).
    private func applyTuning(_ new: ExploreTuning, includeEarlier: Bool? = nil) {
        let changed = new.changedFields(from: tuning)
        let earlier = includeEarlier ?? includeShown
        guard sameViewer, !changed.isEmpty || earlier != includeShown else { return }
        // Invalidate immediately, before the reload Task runs. A late ordinary
        // response must never appear under the private-seller chip or vice versa.
        generation += 1
        findTask?.cancel()
        houseTask?.cancel()
        loaded = false
        includeShown = earlier
        if !changed.isEmpty {
            tuning = new
            new.save(viewer: viewer)
            let event = ExploreSignalEvent.makeTune(changed)
            let owner = ExploreSignalLog.captureOwner(viewer: session.viewerId)
            Task { await ExploreSignalLog.shared.append(event, uploadOwner: owner) }
        }
        Task { await load(bypassCache: true) }
    }

    /// Opens the car's profile when the card has a vehicle; otherwise the card's own listing link (as before).
    private func openProfile(_ item: ExploreFeedItem) {
        if let uuid = item.vehicleId {
            engaged(item, kind: .openProfile)
            openListing = lots[item.id].flatMap(MarketLotRoute.init)
            openVehicle = VehicleHeaderRow(id: uuid, year: item.year, make: item.make, model: item.model, trim: nil,
                                           primary_image_url: item.image, city: item.location, state: nil)
        } else if let link = item.link {
            UIApplication.shared.open(link)
        }
    }

    /// More, less or hide: the feed changes now, and the choice is kept for every later load.
    private func choose(_ choice: ExploreSignalEvent.Choice, _ item: ExploreFeedItem) {
        let key = ExplorePreferences.key(item)
        withAnimation(.easeInOut(duration: 0.25)) {
            switch choice {
            case .more:
                if let key {
                    prefs.prefer(key)
                    feed = ExplorePreferences.promote(feed, after: item.id, key: key)
                }
            case .less:
                if let key { prefs.avoid(key) }
                prefs.hide(item.id)
                feed = ExplorePreferences.demote(feed, removing: item.id, key: key)
            case .hide:
                prefs.hide(item.id)
                feed = ExplorePreferences.removing(feed, id: item.id)
            }
        }
        prefs.save()
        recordShown(item)
        if choice == .more { engaged(item, kind: .choice, choice: choice) }
    }

    /// Read once per settled layout rather than registering visibility observers on every moving
    /// card. On compact screens the per-cell observers could keep a two-column grid in layout.
    private func readVisibleCards() {
        visibleRead?.cancel()
        let opening = generation
        visibleRead = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled, sameViewer, loaded, opening == generation else { return }
            let visible = browseAnchors.visibleCards(columns: browseColumns)
            guard !visible.isEmpty else { return }
            let newIDs = visible.subtracting(impressions.shownIds)
            guard !newIDs.isEmpty else { return }
            if impressions.record(feed.filter { newIDs.contains($0.id) }) { impressions.save() }
        }
    }

    private func recordShown(_ item: ExploreFeedItem) {
        guard sameViewer, loaded else { return }
        if impressions.record([item]) { impressions.save() }
    }

    private func prefetch(after idx: Int) {
        let all = feed
        if ExploreFeedPaging.shouldLoadMore(appeared: idx, count: all.count) { Task { await loadMore() } }
        guard idx + 1 < all.count else { return }
        for j in (idx + 1)..<min(idx + 4, all.count) {
            if let u = CardArtGate.photoURL(all[j].image) {
                Task(priority: .utility) { _ = await RemoteImageCache.shared.image(u, maxPixel: 1280) }
            }
        }
        // Card faces and foils for the next 20 cars (cached or in-flight ids are skipped).
        let next = all[(idx + 1)..<min(idx + 21, all.count)].compactMap(\.vehicleId)
        CardFaceReads.prefetch(next)
        // The glass cards of the next 12, and the photos of the next two cut out before they scroll in.
        guard browseColumns == 1, TradingCardChoice.byRule() else { return }
        VehicleCardReads.prefetch(Array(next.prefix(12)))
        ahead?.cancel()
        ahead = Task(priority: .utility) { for vehicle in next.prefix(2) { await VehicleCardReads.prepare(vehicle) } }
    }

    /// One optional, bounded read per load. Actions and scrolling only reuse
    /// that response, regardless of which arrives first.
    private func readSuggestions(_ tune: ExploreTuning, generation gen: Int) async {
        guard !Task.isCancelled, generation == gen, sameViewer, useActivity else { return }
        let place = tune.place
        do {
            // Only the optional pool is restricted to the last three days of arrivals.
            let board = try await AskBoard.fetch(hours: 72, limit: ExploreFinds.limit,
                                                 lat: place?.lat, lng: place?.lng, radiusMiles: place?.radius,
                                                 selection: .leads)
            guard !Task.isCancelled, generation == gen, sameViewer, useActivity, tune == tuning else { return }
            finds.receive(board.browseCards)
            mixSuggestions()
        } catch {
            if !Task.isCancelled { NSLog("NukeCapture optional Browse suggestions unavailable") }
        }
    }

    private func engaged(_ item: ExploreFeedItem, kind: ExploreSignalEvent.Kind,
                         choice: ExploreSignalEvent.Choice? = nil) {
        guard sameViewer, loaded, !reloading, ExploreFinds.canRead(tuning, enabled: useActivity),
              feed.contains(where: { $0.id == item.id }) else { return }
        finds.opened(item, kind: kind, choice: choice, now: ServerClock.now())
        mixSuggestions()
    }

    private func mixSuggestions() {
        guard !finds.candidates.isEmpty, !feed.isEmpty else { return }
        finds.mix(into: &feed, shown: impressions.shownIds, tune: tuning, prefs: prefs, now: ServerClock.now())
    }

    private func expireSuggestions() {
        guard finds.nextCheck != nil else { return }
        finds.expire(in: &feed, shown: impressions.shownIds, now: ServerClock.now(), enabled: useActivity)
    }

    private func refresh() async {
        // The scroll can cancel its refresh context as the feed changes. Await the
        // read independently. load still enforces the active viewer and generation.
        await Task { await load(bypassCache: true) }.value
    }

    private func load(bypassCache: Bool = false, choosingFrom catalog: [CardCabinet]? = nil) async {
        guard sameViewer else { return }
        findTask?.cancel()
        houseTask?.cancel()
        generation += 1
        let gen = generation
        reloading = true
        loadingMore = false
        defer { if gen == generation { reloading = false } }
        let tune = tuning
        impressions = ExploreFeedImpressions.load(userId: SupabaseService.currentUserId)
        let shown = impressions.excludedIDs(includingShown: includeShown)
        let cursor = includeShown ? nil : impressions.ingestCursor
        // A pull-to-refresh walks more ask pages so the first paint can be larger. The first
        // open still reads one page; the existing empty-page walk / loadMore owns later offsets
        // (including fixture pages that fail at offset 40).
        let askTarget = bypassCache ? ExploreFeedPaging.refreshAskPage : ExploreFeedPaging.askPage
        let askFillPages = bypassCache ? ExploreFeedFreshness.refreshAskFillPages : 1
        async let l = Self.readLive(bypassCache: bypassCache, enabled: !tune.ebayPrivate)
        // The other houses' read starts now and joins later: the first page never waits for it.
        let houseRead = tune.ebayPrivate ? nil : Task { await LiveHouses.readCards(bypassCache: bypassCache) }
        // Read cabinets beside live auctions. Private seller results have their own cursor.
        // Cabinet traversal starts at the last chosen shelf. A revisit
        // must also include matching cars on shelves before that one.
        let requestedCases = !tune.ebayPrivate && !tune.targetedAuctions && !includeShown
        // Catalog availability is independent of the two car sources. Preserve
        // ungrouped browsing and the last case choice if the catalog times out.
        let result: [CardCabinet]?
        if !requestedCases { result = [] }
        else if let catalog { result = catalog }
        else { result = try? await CardCabinets.read(hours: ExploreFeedPaging.askHours) }
        guard !Task.isCancelled, gen == generation, sameViewer else { return }
        let cabs = result ?? []
        let start = CardCabinets.start(picked: cabinetPick, in: cabs)
        // A pull-to-refresh asks the board how many asks landed since the newest one this person was shown.
        async let a = Self.readUnseenClassified(tune, shown: shown, cursor: cursor,
                                                target: askTarget, start: ExploreFeedPaging.AskKey(), fillPages: askFillPages,
                                                newSince: bypassCache ? cursor : nil, cabinet: start)
        let (lr, ar) = await (l, a)
        guard !Task.isCancelled, gen == generation, sameViewer else { return }
        let liveRows: [(item: ExploreFeedItem, lot: LiveAuction)]
        switch lr {
        case .success(let rows): liveRows = rows; liveFailure = nil
        case .failure(let error): liveRows = []; liveFailure = ReadFailure.text(error)
        }
        switch ar {
        case .success(let filled):
            askAll = filled.items
            askKey = filled.next
            askExhausted = filled.exhausted
            askLimited = filled.limited
            askFailure = nil
            newSince = bypassCache ? filled.newSince : nil
        case .failure(let error):
            askAll = []; askKey = ExploreFeedPaging.AskKey(); askExhausted = true; askLimited = false
            askFailure = ReadFailure.text(error)
            newSince = nil
        }
        lots = Dictionary(liveRows.map { ($0.item.id, $0.lot) }, uniquingKeysWith: { first, _ in first })
        let rawLive = liveRows.map { $0.item }
        rawLoaded = ExploreFeedItem.interleave(live: rawLive, classified: askAll)
        // Unseen lots, newly ingested first, then the unseen backlog. Not soonest-to-end. Walking cabinets, only the
        // starting cabinet's lots; the walk takes the next cabinet's from liveBoard when this one runs out.
        recoveredCases = []
        casesUnavailable = result == nil
        cabinets = cabs
        cabinet = start
        liveBoard = ExploreFeedFreshness.ordered(tune.apply(rawLive), shown: shown, cursor: cursor)
        liveAll = start.map { CardCabinets.live(liveBoard, cabinet: $0, in: cabs) } ?? liveBoard
        cabinetOf = [:]
        if let start { for item in liveAll + askAll { cabinetOf[item.id] = start } }
        let page = ExploreFeedFreshness.firstPage(live: liveAll, classified: askAll, shown: [], cursor: cursor,
                                                  liveLimit: ExploreFeedPaging.refreshLivePage,
                                                  askLimit: askTarget)
        live = Array(liveAll.prefix(page.liveTaken))
        liveShown = page.liveTaken
        classified = Array(askAll.prefix(page.askTaken))
        askShown = page.askTaken
        #if DEBUG
        // Exercise the real end-of-range UI without making 125 fixture page requests.
        if FixtureBackend.isActive && FixtureBackend.scenario.hasSuffix("-ceiling") && !askExhausted {
            askKey = ExploreFeedPaging.AskKey(offset: 4_960)
        }
        #endif
        moreFailure = nil
        morePaused = false
        finds.beginLoad()
        feed = ExplorePreferences.apply(page.cards, prefs)
        // The first page's faces and foils, asked for before its cards mount (later pages: prefetch(after:)).
        CardFaceReads.prefetch(feed.prefix(20).compactMap(\.vehicleId))
        if browseColumns == 1, TradingCardChoice.byRule() { VehicleCardReads.prefetch(feed.prefix(12).compactMap(\.vehicleId)) }
        let hadRows = !liveRows.isEmpty || !askAll.isEmpty || !shown.isEmpty
        caughtUp = feed.isEmpty && !hasMore && hadRows && !shown.isEmpty && !liveFailed && !askFailed
        loaded = true
        reloading = false
        if ExploreFinds.canRead(tune, enabled: useActivity) {
            findTask = Task(priority: .utility) { await readSuggestions(tune, generation: gen) }
        }
        housesFailed = false
        if let houseRead { houseTask = Task { await joinHouses(houseRead, generation: gen) } }
        // With no visible first-page cards, no card can trigger prefetch. Continue
        // through the same bounded empty-page search used while scrolling.
        if feed.isEmpty && hasMore { await loadMore() }
        guard !Task.isCancelled, gen == generation, sameViewer else { return }
        if feed.isEmpty && !hasMore && hadRows && !shown.isEmpty && !liveFailed && !askFailed {
            caughtUp = true
        }
        // The projection board only fills in the lots' rails (about 220 KB); the cards don't wait for it.
        guard !tune.ebayPrivate else { finish = nil; return }
        let board = await FinishBoard.fetch()
        guard !Task.isCancelled, gen == generation, sameViewer else { return }
        estimateClock = ServerClock.now()
        finish = board
    }

    /// The other houses' lots, added behind the cards already on screen. Bring a Trailer's row wins a lot both list.
    private func joinHouses(_ read: Task<Result<[(item: ExploreFeedItem, lot: LiveAuction)], Error>, Never>,
                            generation gen: Int) async {
        let result = await read.value
        // A page being assembled holds its place in liveAll; join between pages.
        while loadingMore, !Task.isCancelled, gen == generation { try? await Task.sleep(for: .milliseconds(100)) }
        guard !Task.isCancelled, gen == generation, sameViewer else { return }
        guard case .success(let rows) = result else { housesFailed = true; return }
        let new = rows.filter { lots[$0.item.id] == nil }
        guard !new.isEmpty else { return }
        for row in new { lots[row.item.id] = row.lot }
        appendRaw(new.map(\.item))
        let shown = impressions.excludedIDs(includingShown: includeShown)
        let cursor = includeShown ? nil : impressions.ingestCursor
        let incoming = ExploreFeedFreshness.ordered(tuning.apply(new.map(\.item)), shown: shown, cursor: cursor)
        guard !incoming.isEmpty else { return }
        let ended = !hasMore
        liveBoard = ExploreFeedFreshness.ordered(liveBoard + incoming, shown: shown, cursor: cursor)
        if let cabinet {
            // This cabinet's lots mix into what is left of it; lots of a cabinet already walked past follow, under
            // their own cabinet; a later cabinet takes its own from liveBoard when the walk gets there.
            let here = CardCabinets.live(incoming, cabinet: cabinet, in: cabinets)
            let start = CardCabinets.start(picked: cabinetPick, in: cabinets) ?? cabinet
            let passed = CardCabinets.walk.drop { $0 != start }.prefix { $0 != cabinet }
            liveAll = ExploreFeedFreshness.appendPage(existing: liveAll, shownCount: liveShown, incoming: here,
                                                      shown: shown, cursor: cursor)
            for item in here { cabinetOf[item.id] = cabinet }
            for c in passed {
                let shelf = CardCabinets.live(incoming, cabinet: c, in: cabinets)
                for item in shelf { cabinetOf[item.id] = c }
                liveAll += shelf
            }
            cabinets = CardCabinets.reaching(unshelved: CardCabinets.live(incoming, cabinet: 0, in: cabinets).count, in: cabinets)
        } else {
            liveAll = ExploreFeedFreshness.appendPage(existing: liveAll, shownCount: liveShown, incoming: incoming,
                                                      shown: shown, cursor: cursor)
        }
        // The last card is already on screen and will not ask for a page again.
        if hasMore, ended || feed.isEmpty {
            caughtUp = false
            await loadMore()
        }
    }

    /// The next page: the next slice of unseen lots and the next page of unseen asks, assembled
    /// with the same freshness rule and saved choices, and no card already in the feed.
    private func loadMore() async {
        guard loaded, sameViewer, !reloading, !loadingMore, hasMore,
              !moreFailed || liveShown < liveAll.count || askShown < askAll.count else { return }
        let gen = generation
        loadingMore = true
        morePaused = false
        defer { if gen == generation { loadingMore = false } }
        let tune = tuning
        let shown = impressions.excludedIDs(includingShown: includeShown)
        let cursor = includeShown ? nil : impressions.ingestCursor
        for _ in 0..<ExploreFeedPaging.maxEmptyPages {
            // This cabinet has run out: walk on to the next one, its lots after this one's, its asks from a fresh key.
            if liveShown >= liveAll.count, askShown >= askAll.count, askExhausted, !moreFailed, let next = nextCabinet {
                cabinet = next
                let shelf = CardCabinets.live(liveBoard, cabinet: next, in: cabinets)
                for item in shelf { cabinetOf[item.id] = next }
                liveAll += shelf
                askKey = ExploreFeedPaging.AskKey()
                askExhausted = false
                askLimited = false
            }
            let nextLive = Array(liveAll.dropFirst(liveShown).prefix(ExploreFeedPaging.livePage))
            var nextAsks: [ExploreFeedItem] = []
            if askShown < askAll.count {
                nextAsks = Array(askAll.dropFirst(askShown).prefix(ExploreFeedPaging.askPage))
            } else if !askExhausted && !moreFailed {
                switch await Self.readClassified(tune, key: askKey, pageSize: ExploreFeedPaging.askPage, cabinet: cabinet) {
                case .failure(let error):
                    guard !Task.isCancelled, gen == generation, sameViewer else { return }
                    moreFailure = ReadFailure.text(error)
                case .success(let page):
                    guard !Task.isCancelled, gen == generation, sameViewer else { return }
                    appendRaw(page.items)
                    if let cabinet {
                        for item in page.items { cabinetOf[item.id] = cabinet }
                    }
                    let progress = ExploreFeedPaging.advance(askKey, read: page.read, asked: page.asked, next: page.next)
                    askKey = progress.key
                    askExhausted = progress.exhausted
                    askLimited = progress.limited
                    askAll = ExploreFeedFreshness.appendPage(existing: askAll, shownCount: askShown,
                                                             incoming: tune.apply(page.items),
                                                             shown: shown, cursor: cursor)
                    nextAsks = Array(askAll.dropFirst(askShown).prefix(ExploreFeedPaging.askPage))
                }
            }
            guard !Task.isCancelled, gen == generation, sameViewer else { return }
            liveShown += nextLive.count
            askShown += nextAsks.count
            live += nextLive
            classified += nextAsks
            let fresh = ExploreFeedPaging.nextCards(live: nextLive, classified: nextAsks,
                                                    existing: Set(feed.map(\.id)).subtracting(finds.inserted), prefs: prefs)
            let additions = finds.excludingSuggestions(fresh, feed: feed)
            feed += additions
            if !additions.isEmpty || !hasMore || (moreFailed && liveShown >= liveAll.count && askShown >= askAll.count) {
                return
            }
        }
        if !Task.isCancelled, gen == generation, hasMore,
           !moreFailed || liveShown < liveAll.count || askShown < askAll.count { morePaused = true }
    }

    /// Keep the unfiltered sample in the same interleave order the feed uses, without repeating a card.
    private func appendRaw(_ items: [ExploreFeedItem]) {
        var have = Set(rawLoaded.map(\.id))
        let fresh = items.filter { have.insert($0.id).inserted }
        guard !fresh.isEmpty else { return }
        let liveItems = rawLoaded.filter { $0.kind == .live } + fresh.filter { $0.kind == .live }
        let askItems = rawLoaded.filter { $0.kind == .classified } + fresh.filter { $0.kind == .classified }
        rawLoaded = ExploreFeedItem.interleave(live: liveItems, classified: askItems)
    }

    /// Every open lot. Order is applied later by ingest time (ExploreFeedFreshness), not by auction end.
    /// `bypassCache` is true for a pull-to-refresh so the 30-second live-board cache cannot satisfy it.
    private static func readLive(bypassCache: Bool, enabled: Bool) async -> Result<[(item: ExploreFeedItem, lot: LiveAuction)], Error> {
        do {
            guard enabled else { return .success([]) }
            let board = try await LiveBoard.fetch(maxAge: bypassCache ? 0 : 30)
            return .success(board.open(at: Date()).map { (ExploreFeedItem.from($0), $0) })
        } catch { return .failure(error) }
    }

    /// Walk classified_ask_board pages until at least `target` unseen cards are in hand, or the
    /// board / fill cap is reached. Server paging is still by listed_at; freshness order is applied here.
    private static func readUnseenClassified(_ tune: ExploreTuning, shown: Set<String>, cursor: Date?,
                                             target: Int, start: ExploreFeedPaging.AskKey, fillPages: Int,
                                             newSince since: Date? = nil, cabinet: Int? = nil) async
        -> Result<(items: [ExploreFeedItem], next: ExploreFeedPaging.AskKey, exhausted: Bool, limited: Bool, newSince: Int?), Error> {
        if tune.targetedAuctions { return .success(([], start, true, false, nil)) }
        var collected: [ExploreFeedItem] = []
        var key = start
        var exhausted = false
        var limited = false
        var newCount: Int?
        var lastError: Error?
        // Always page the board 40 at a time (or the tuned size inside readClassified). The
        // larger refresh batch is built by walking more pages, not by asking the board for 80.
        pageLoop: for i in 0..<max(fillPages, 1) {
            switch await readClassified(tune, key: key, pageSize: ExploreFeedPaging.askPage, newSince: i == 0 ? since : nil,
                                        cabinet: cabinet) {
            case .failure(let error):
                lastError = error
                break pageLoop
            case .success(let page):
                if i == 0 { newCount = page.newSince }
                let progress = ExploreFeedPaging.advance(key, read: page.read, asked: page.asked, next: page.next)
                key = progress.key
                exhausted = progress.exhausted
                limited = progress.limited
                collected.append(contentsOf: tune.apply(page.items))
                let unseen = ExploreFeedFreshness.unseen(collected, shown: shown)
                if unseen.count >= target || exhausted { break pageLoop }
            }
        }
        if collected.isEmpty, let lastError { return .failure(lastError) }
        return .success((ExploreFeedFreshness.ordered(collected, shown: shown, cursor: cursor), key, exhausted, limited, newCount))
    }

    /// One page of asks from `key`: the cards, how many rows the board returned and how many were asked for
    /// (fewer returned than asked means the board has no more), the keyset for the next page, and the count of asks
    /// first seen after `newSince` when it was sent.
    private static func readClassified(_ tune: ExploreTuning, key: ExploreFeedPaging.AskKey, pageSize: Int,
                                       newSince: Date? = nil, cabinet: Int? = nil) async
        -> Result<(items: [ExploreFeedItem], read: Int, asked: Int, next: AskCursor?, newSince: Int?), Error> {
        let place = tune.place
        // A filter applied here to rows already read needs more rows to land on.
        let limit = tune.hasLocalFilters ? ExploreFeedPaging.tunedAskPage : pageSize
        do {
            let board = try await AskBoard.fetch(hours: ExploreFeedPaging.askHours, sort: .newest, limit: limit,
                                                 offset: key.offset,
                                                 lat: place?.lat, lng: place?.lng, radiusMiles: place?.radius,
                                                 before: key.before, newSince: newSince, cabinet: cabinet,
                                                 selection: tune.ebayPrivate ? .ebayPrivate : .ordinary)
            let items = board.browseCards
            return .success((items, board.rows.count, limit, board.next, board.new_since))
        } catch { return .failure(error) }
    }
}

/// What sits on a photo page: the amount and what kind it is (the bid is a door for a live lot with a
/// bid reading), and the red countdown (a door). Shared by the pager card and the plain hero card.
struct ExploreCardOverlay: View {
    let item: ExploreFeedItem
    var hasBidReading = false
    var onDrill: ((ExploreCardDrill) -> Void)? = nil
    /// The price rail for the amount (nil keeps the bare amount) and what a long press on it does.
    var rail: ExplorePriceRail? = nil
    var onWhy: (() -> Void)? = nil

    var body: some View {
        TimelineView(ExploreClockSchedule(ends: item.endsAt)) { ctx in
            let now = ServerClock.now(ctx.date)
            HStack(alignment: .bottom) {
                if item.amount != nil {
                    priceButton(now: now)
                }
                Spacer(minLength: NukeSpace.sm)
                if let ends = item.endsAt {
                    let text = item.liveStatusUnavailable ? "Status unavailable" : ExploreClock.text(ends: ends, now: now)
                    if let onDrill, !item.liveStatusUnavailable {
                        ExploreDoor(kind: .clock, item: item, alignment: .bottomTrailing, open: onDrill) { clock(text) }
                            .accessibilityValue(Text(text))
                    } else {
                        clock(text)
                    }
                }
            }
        }
    }

    /// The price is a button: a tap opens the evidence behind it ("Why this range"; a live lot without that
    /// stack opens its bid reading). It looks like one: a chip with a chevron, not a number painted on a photo.
    @ViewBuilder private func priceButton(now: Date) -> some View {
        let action: (() -> Void)? = onWhy ?? {
            guard let onDrill, hasBidReading, item.kind == .live else { return nil }
            return { onDrill(ExploreCardDrill(kind: .bid, item: item)) }
        }()
        if let action {
            Button {
                Haptics.drill(depth: 1)
                action()
            } label: {
                priceChip(tappable: true, now: now)
            }
            .buttonStyle(ExplorePriceButtonStyle())
            .accessibilityHint(Text("Shows the evidence behind this price."))
        } else {
            priceChip(tappable: false, now: now)
        }
    }

    private func priceChip(tappable: Bool, now: Date) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                Text(priceLabel(now: now))
                    .font(.system(.caption, design: .rounded).weight(.semibold))
                    .foregroundStyle(.white.opacity(0.9))
                if tappable {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white.opacity(0.85))
                }
            }
            if let rail {
                ExplorePriceRailView(item: item, rail: rail, showsLabel: false)
            } else {
                // No range to place it in: the amount stays small, under its label, never a headline.
                Text(item.displayedAmount)
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.white)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        // Liquid Glass only while the chip is a button (it opens the evidence); with nothing to open it is a reading.
        .modifier(PriceChipGround(tappable: tappable))
        .frame(minHeight: NukeSize.minTap)
        .contentShape(Rectangle())
    }

    /// In a lot's last hour the label says how old the bid on record is, since the board is rebuilt every
    /// 2 minutes and the house's bid can move faster than that.
    private func priceLabel(now: Date) -> String { Self.priceLabel(item: item, now: now) }

    /// Shared with the Liquid Glass card (ExploreGlassCard.swift) so both cards say the same thing.
    static func priceLabel(item: ExploreFeedItem, now: Date) -> String {
        guard item.kind == .live, !item.noBidsYet else { return item.amountLabel }
        if item.liveStatusUnavailable {
            return item.recordUpdatedAt.map { "Bid on record · " + ExploreAnalytics.ago($0, now: now) } ?? "Bid on record"
        }
        guard let ends = item.endsAt else { return item.amountLabel }
        guard ends.timeIntervalSince(now) < 3600, let at = item.recordUpdatedAt else { return item.amountLabel }
        return "Bid on record · " + ExploreAnalytics.ago(at, now: now)
    }

    private func clock(_ text: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: "clock").font(.caption2.weight(.bold))
            Text(text).lineLimit(1)
        }
        .font(.nukePill.monospacedDigit())
        .foregroundStyle(Color.red)
        .padding(.horizontal, 10).padding(.vertical, 6)
        .nukePlate(in: Capsule(), onPhoto: true)
    }
}

private struct PriceChipGround: ViewModifier {
    let tappable: Bool

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        if tappable {
            content.glassEffect(.regular.interactive(), in: shape) // glass-control: price button
        } else {
            content.nukePlate(in: shape, onPhoto: true)
        }
    }
}

/// A single schedule drives both the bid-age label and countdown. It reaches the one-hour boundary
/// exactly, then ticks every second; distant or long-unconfirmed lots update every 30 seconds.
struct ExploreClockSchedule: TimelineSchedule {
    let ends: Date?

    func entries(from startDate: Date, mode: Mode) -> AnySequence<Date> {
        let offset = ServerClock.offset
        return AnySequence(sequence(first: startDate) { date in
            let now = date.addingTimeInterval(offset)
            return date.addingTimeInterval(ExploreClock.nextInterval(ends: ends, now: now))
        })
    }
}

/// A pressed price chip sinks a little; the tap lands as a button, not as decoration.
struct ExplorePriceButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// The card's countdown. Pure, so it is unit-tested (ExploreFeedTests).
enum ExploreClock {
    /// At the recorded end, allow time for a soft-close extension. If the board cannot confirm a status
    /// for 15 minutes, do not keep claiming the lot is closing.
    static func text(ends: Date, now: Date) -> String {
        let s = Int(ends.timeIntervalSince(now).rounded(.down))
        if s <= -900 { return "Status unknown" }
        if s <= 0 { return "Closing" }
        if s < 3600 { return String(format: "%d:%02d", s / 60, s % 60) }
        if s < 86_400 { return "\(s / 3600)h \((s % 3600) / 60)m" }
        return "\(s / 86_400)d \((s % 86_400) / 3600)h"
    }

    /// How often the card's clock redraws.
    static func tick(ends: Date, now: Date) -> TimeInterval {
        let left = ends.timeIntervalSince(now)
        return left > -900 && left < 3600 ? 1 : 30
    }

    /// Do not jump over the transition into the last hour when the current interval is 30 seconds.
    static func nextInterval(ends: Date?, now: Date) -> TimeInterval {
        guard let ends else { return 30 }
        let left = ends.timeIntervalSince(now)
        if left > 3600 { return max(0.001, min(30, left - 3600)) }
        return left > -900 ? 1 : 30
    }

    /// A lot within 3 minutes of its recorded end, or up to 15 minutes past it, needs a fresh board read.
    static func needsRefresh(_ items: [ExploreFeedItem], now: Date) -> Bool {
        items.contains { item in
            guard item.kind == .live, let ends = item.endsAt else { return false }
            let left = ends.timeIntervalSince(now)
            return left < 180 && left > -900
        }
    }
}

/// The source door: the mark (or the source's text pill when no mark is known) as one tap target.
struct ExploreSourceDoor: View {
    let item: ExploreFeedItem
    let onDrill: (ExploreCardDrill) -> Void

    var body: some View {
        ExploreDoor(kind: .source, item: item, open: onDrill) {
            if let url = item.sourceLogoURL { NukeSourceLogo(url: url, name: item.source) } else { NukePill(text: item.source) }
        }
    }
}

/// When Browse's scroll rolls Explore's bars away. Scrolling down 12 pt or more past the top band hides them;
/// scrolling up 12 pt or more from the deepest point, or returning to the top band, brings them back. The anchor
/// is the turning point the current direction is measured from, so slow scrolls count the same as fast ones.
enum ExploreChromeScroll {
    static let topBand: CGFloat = 60
    static let threshold: CGFloat = 12

    struct Reading: Equatable {
        let offset: CGFloat
        let inset: CGFloat
    }

    /// How long the bars hold after a flip. Hiding or showing them changes the scroll's insets and moves its
    /// offset with no finger on the glass, in as many geometry callbacks as the system sends (on a slow CI
    /// simulator the bars flipped back and forth until the main thread was busy for 30 s). Holding re-anchors
    /// on every reading instead, so the bars change at most twice a second whatever the scroll view reports.
    static let settle: TimeInterval = 0.5

    /// One scroll geometry reading: the bars' next state, the anchor, and when they last flipped.
    /// `dragging`: a finger is on the scroll. Hidden bars come back mid-scroll only on a drag up; a scroll moving by
    /// itself (coasting, settling) re-anchors instead. Measured on the browse-paging fixture (iPhone 17 Pro,
    /// 2026-12-04): after a swipe the feed coasted to 297 pt and then reversed 12 pt with no finger on it, which
    /// brought the bars straight back. The top band shows them in any phase.
    static func read(hidden: Bool, anchor: CGFloat, lastFlip: TimeInterval, old: Reading, new: Reading,
                     now: TimeInterval, dragging: Bool = true) -> (hidden: Bool, anchor: CGFloat, lastFlip: TimeInterval) {
        guard old.inset == new.inset, now - lastFlip >= settle else { return (hidden, new.offset, lastFlip) }
        let next = step(hidden: hidden, anchor: anchor, offset: new.offset)
        if hidden, !next.hidden, !dragging, new.offset > topBand { return (true, new.offset, lastFlip) }
        return (next.hidden, next.anchor, next.hidden == hidden ? lastFlip : now)
    }

    /// The reading of one scroll geometry: the offset below the top inset, clamped to the bottom edge. Past the edge
    /// the scroll rubber-bands back by itself as it settles (12 pt on the browse-paging fixture's last card, inside
    /// the deceleration), which would otherwise read as a scroll up and bring the bars straight back.
    static func reading(_ g: ScrollGeometry) -> Reading {
        reading(offsetY: g.contentOffset.y, insetTop: g.contentInsets.top, insetBottom: g.contentInsets.bottom,
                contentHeight: g.contentSize.height, containerHeight: g.containerSize.height)
    }

    static func reading(offsetY: CGFloat, insetTop: CGFloat, insetBottom: CGFloat, contentHeight: CGFloat,
                        containerHeight: CGFloat) -> Reading {
        let offset = offsetY + insetTop
        // The deepest resting offset: the content's end at the container's bottom, above the bottom inset.
        let bottom = max(0, contentHeight + insetTop + insetBottom - containerHeight)
        return Reading(offset: min(offset, bottom), inset: insetTop)
    }

    static func step(hidden: Bool, anchor: CGFloat, offset: CGFloat) -> (hidden: Bool, anchor: CGFloat) {
        if offset <= topBand { return (false, offset) }
        if hidden {
            let deepest = max(anchor, offset)
            return deepest - offset >= threshold ? (false, offset) : (true, deepest)
        }
        let shallowest = min(anchor, offset)
        return offset - shallowest >= threshold ? (true, offset) : (false, shallowest)
    }
}
