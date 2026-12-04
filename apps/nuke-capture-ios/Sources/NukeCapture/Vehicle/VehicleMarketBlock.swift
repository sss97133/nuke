// VehicleMarketBlock.swift — where the car stands on the market, on the vehicle screen.
//
// Owner, 2026-12-04, on a live Bring a Trailer lot opened from Browse: the venue row said the venue twice (its
// logo and "Listed on Bring a Trailer"), gave the seller no room, and nothing on the screen said the car was live.
// This block states the car's market state first (a live lot: live, time left, the bid), draws the venue as its
// logo once, prints the lot's measured engagement with the clock it was read at, and gives the seller a line of
// their own with their recorded sales. Every figure comes from a reader the app already had:
//   market_pulse_live (LiveBoard)      the open lot: bid, end
//   card_lot_engagement                bids, bidders, comments, views, watchers, and page_read_at
//   live_finish_episode_estimates      the finish estimate bound to this lot's listing (EpisodeFinish); the
//                                      vehicle-keyed board when that reader holds none, and then with the same
//                                      "match unconfirmed" line the heat sheet prints
//   actor_profile_read                 the seller's listings and sell-through (auction_events_canonical), the
//                                      measure the row opens; get_seller_stats (sold bat_listings only) stands in
//                                      when it has a sale, and its zero is never printed
// A figure its reader does not return is not drawn. The lot, its figures and the estimate are read again while
// the lot is open, and what depends on the clock (open, estimate current for this bid) is checked when drawn. get_platform_vehicle_stats is not read: on 2026-12-04 it
// returned nulls for every field (its sources, external_listings and market_trends, hold nothing current).

import SwiftUI
import Supabase

// MARK: Rules (pure)

/// What the vehicle screen draws for a car in a given state. Pure, so the tests hold the rules.
enum VehicleScreenRules {
    /// The profile reader's event kind for an auction listing. While the lot is open that event is the car's
    /// present state, not a past event.
    static let liveEpisodeKind = "auction_listed"

    /// An owner's section (work, labor) draws for the owner, and for anyone when it has something to show.
    static func showsOwnerSection(isOwner: Bool, hasContent: Bool) -> Bool { isOwner || hasContent }

    /// The dated past events: the reader's days, less the open lot's own listing event. That event is the one
    /// dated the day the open lot was listed (the board's listed_at), or the day either side of it (the timeline
    /// keeps a date, the board an instant). With no open lot, no listed date or no listing event on those days,
    /// nothing is held out: an earlier listing is history. A day left with no event is dropped.
    static func pastDays(_ days: [ProfileSection.TimelineDay], openLotListedDay: String?) -> [ProfileSection.TimelineDay] {
        guard let listed = openLotListedDay.flatMap(dayNumber),
              let at = days.indices
                  .filter({ (days[$0].kinds[liveEpisodeKind] ?? 0) > 0 })
                  .compactMap({ i in dayNumber(days[i].day).map { (i, abs($0 - listed)) } })
                  .filter({ $0.1 <= 1 })
                  .min(by: { $0.1 < $1.1 })?.0
        else { return days }
        var out = days
        var kinds = out[at].kinds
        let left = (kinds[liveEpisodeKind] ?? 0) - 1
        kinds[liveEpisodeKind] = left > 0 ? left : nil
        if kinds.isEmpty { out.remove(at: at) } else { out[at] = ProfileSection.TimelineDay(day: out[at].day, kinds: kinds) }
        return out
    }

    /// A "yyyy-MM-dd…" day as a day count, so two days can be compared across a month's end.
    static func dayNumber(_ day: String) -> Int? {
        let parts = day.prefix(10).split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC") ?? .gmt
        guard let date = utc.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])) else { return nil }
        return Int((date.timeIntervalSince1970 / 86_400).rounded(.down))
    }

    /// The UTC day of an instant, in the timeline's own form.
    static func utcDay(_ date: Date?) -> String? {
        guard let date else { return nil }
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC") ?? .gmt
        let c = utc.dateComponents([.year, .month, .day], from: date)
        guard let y = c.year, let m = c.month, let d = c.day else { return nil }
        return String(format: "%04d-%02d-%02d", y, m, d)
    }

    /// A lot is open while its recorded end is ahead of the clock (LiveBoard.open's rule), asked again each time
    /// the block is drawn: a snapshot read while the lot was open does not stay open.
    static func lotIsOpen(endsAt: Date?, now: Date) -> Bool { endsAt.map { $0 > now } ?? false }

    /// An estimate is this bid's while it is recent and was made at the bid now shown (FinishBoard's rule).
    static func currentFinish(_ f: FinishEstimate?, bid: Double?, now: Date) -> FinishEstimate? {
        guard let f, FinishBoard.isRecent(f.estimatedAt, now: now),
              let bid, bid.isFinite, bid > 0, let at = f.bidAtEstimate, at.isFinite, at == bid else { return nil }
        return f
    }

    /// The estimate the block may print for the open lot. The listing-bound reader's estimate is this lot's.
    /// Without one (measured 2026-12-04: it answers for the lots the vehicle-keyed board withholds, and holds no
    /// row for most others), the vehicle-keyed board's estimate is drawn, marked as not bound to the listing so
    /// the block says so, as the heat sheet does.
    static func finishToDraw(episode: FinishEstimate?, vehicleLevel: FinishEstimate?, bid: Double?, now: Date) -> MarketFinish? {
        if let bound = currentFinish(episode, bid: bid, now: now) { return MarketFinish(estimate: bound, boundToListing: true) }
        return currentFinish(vehicleLevel, bid: bid, now: now).map { MarketFinish(estimate: $0, boundToListing: false) }
    }

    /// The seller's selling measures as one short line, from actor_profile_read's "Selling" section. Counts, not
    /// a percent, while fewer than ten listings have an outcome ("3 listings · 2 sold · 1 no result yet"): the
    /// counts are the population. From ten on, the percent with its denominator ("42 listings · 86% of 40 sold").
    /// The reader's sell-through is sold ÷ (sold + ended without a sale), to one decimal, so the sold count is
    /// that percent of the listings with an outcome. A listing with no recorded outcome may be open or may have
    /// ended without its result being recorded; the reader does not say which, so the line does not either.
    /// Nil when the section holds no listing count.
    static func sellingLine(_ section: ProfileSection.Measures?) -> String? {
        guard let section,
              let listings = section.items.first(where: { $0.unit == "listings" }), listings.value.isFinite, listings.value >= 1
        else { return nil }
        let total = Int(listings.value.rounded())
        let withOutcome = min(max(section.coverage.n, 0), total)
        let rate = section.items.first(where: { $0.unit == "%" })?.value
        var parts = ["\(total.formatted()) listing\(total == 1 ? "" : "s")"]
        if withOutcome > 0, let rate, rate.isFinite {
            if withOutcome >= 10 {
                parts.append("\(Int(rate.rounded()))% of \(withOutcome.formatted()) sold")
            } else {
                let sold = min(withOutcome, max(0, Int((rate * Double(withOutcome) / 100).rounded())))
                if sold > 0 { parts.append("\(sold) sold") }
                if withOutcome - sold > 0 { parts.append("\(withOutcome - sold) not sold") }
            }
        }
        if total - withOutcome > 0 { parts.append("\((total - withOutcome).formatted()) no result yet") }
        return parts.joined(separator: " · ")
    }

    /// A buyer's next step is offered on a car that is on offer and is not the viewer's.
    static func offersBuyerStep(isOwner: Bool, onOffer: Bool) -> Bool { !isOwner && onOffer }

    /// The venue's name from the lot's own link; nil when the host is not one the app has a mark for.
    static func venueName(listingURL: String?) -> String? {
        guard let host = listingURL.flatMap({ URL(string: $0)?.host?.lowercased() }) else { return nil }
        if host.hasSuffix("bringatrailer.com") { return "Bring a Trailer" }
        if host.hasSuffix("carsandbids.com") { return "Cars & Bids" }
        if host.hasSuffix("pcarmarket.com") { return "PCARMARKET" }
        if host.hasSuffix("collectingcars.com") { return "Collecting Cars" }
        return nil
    }

    /// Up to two letters for a handle with no picture ("@sample" → "SA", "@old_iron" → "OI").
    static func initials(_ handle: String) -> String {
        let name = handle.trimmingCharacters(in: CharacterSet(charactersIn: "@ ").union(.whitespacesAndNewlines))
        let parts = name.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
        let letters: [Character] = parts.count >= 2
            ? parts.prefix(2).compactMap(\.first)
            : Array(name.filter { $0.isLetter || $0.isNumber }.prefix(2))
        return String(letters).uppercased()
    }

    /// The seller's recorded sales as one line, from get_seller_stats. Nil when the reader has no sale.
    static func sellerLine(_ r: SellerRecord) -> String? {
        guard let n = r.sales_count, n > 0 else { return nil }
        var parts = ["\(n.formatted()) sale\(n == 1 ? "" : "s") on record"]
        let money: (Double?) -> String? = { v in
            guard let v, v.isFinite, v > 0 else { return nil }
            return v.formatted(.currency(code: "USD").precision(.fractionLength(0)))
        }
        if n == 1 { if let m = money(r.total_hammer_usd) { parts.append(m) } }
        else if let m = money(r.avg_hammer_usd) { parts.append("average \(m)") }
        let first = r.first_sale.map { String($0.prefix(4)) }, last = r.last_sale.map { String($0.prefix(4)) }
        if let first, let last { parts.append(first == last ? first : "\(first) to \(last)") }
        return parts.joined(separator: " · ")
    }
}

/// A finish estimate and whether its reader bound it to the open lot's listing.
struct MarketFinish: Equatable {
    let estimate: FinishEstimate
    let boundToListing: Bool
}

/// One row of get_seller_stats: a Bring a Trailer handle's sold bat_listings rows. Not every sale the ledger
/// holds is in that table, so a zero here is "none in that table", never "no sale".
struct SellerRecord: Decodable, Equatable {
    let sales_count: Int?
    let total_hammer_usd: Double?
    let avg_hammer_usd: Double?
    let first_sale: String?
    let last_sale: String?
}

// MARK: The block

struct VehicleMarketBlock: View {
    let vehicleId: String
    /// The screen already draws a live strip above (the owner's own listing, or the arbitrated pulse): the state
    /// line is not said twice.
    var stateShownAbove = false
    /// Changes when the screen hears of a live update for this car (its arbitrated pulse row): the lot is read again.
    var refreshKey: String = ""
    /// Reports whether an open lot was found, the venue this block drew (so no other row names it again) and
    /// the day the open lot was listed (so the screen holds that one listing event out of the past events).
    var onState: (_ live: Bool, _ venue: String?, _ listedDay: String?) -> Void = { _, _, _ in }

    @State private var heldLot: LiveAuction?
    @State private var engagement: CardLotEngagement?
    @State private var heldFinish: MarketFinish?
    @State private var seller: Seller?
    @State private var loaded = false
    /// The clock the block was last checked at; moving it redraws the block so the checks below run again.
    @State private var checkedAt = ServerClock.now()
    @State private var finishReadAt = Date.distantPast

    /// The lot, while its end is still ahead of the clock.
    private var lot: LiveAuction? {
        guard let heldLot, VehicleScreenRules.lotIsOpen(endsAt: heldLot.endsAtDate, now: max(checkedAt, ServerClock.now())) else { return nil }
        return heldLot
    }
    /// The estimate, while it is recent and was made at the bid shown.
    private var finish: MarketFinish? {
        guard let heldFinish, let lot,
              VehicleScreenRules.currentFinish(heldFinish.estimate, bid: lot.currentBid, now: max(checkedAt, ServerClock.now())) != nil
        else { return nil }
        return heldFinish
    }

    struct Seller: Equatable {
        let handle: String
        let route: ActorRoute?
        var avatar: URL?
        /// The handle's row from get_seller_stats; nil when the read failed.
        var record: SellerRecord?
        /// The "Selling" measures of actor_profile_read for the handle's identity; nil until read, or when it has none.
        var selling: ProfileSection.Measures?

        static func == (a: Seller, b: Seller) -> Bool {
            a.handle == b.handle && a.route == b.route && a.avatar == b.avatar && a.record == b.record
                && VehicleScreenRules.sellingLine(a.selling) == VehicleScreenRules.sellingLine(b.selling)
        }
    }

    /// The words under the handle: the actor read's selling measures (the fuller population, and what the row
    /// opens); else the sold-lot table's count when it holds a sale. That table does not hold every sale, so its
    /// zero prints nothing: no reader here can say a seller has no sale.
    static func sellerWords(record: SellerRecord?, selling: ProfileSection.Measures?) -> String? {
        VehicleScreenRules.sellingLine(selling) ?? record.flatMap(VehicleScreenRules.sellerLine)
    }

    /// The venue of the open lot. A car that is not on offer gets no venue mark here: its sale price line
    /// already carries the venue's mark.
    private var venueName: String? {
        guard let lot else { return nil }
        return VehicleScreenRules.venueName(listingURL: lot.listingUrl) ?? (seller != nil ? "Bring a Trailer" : nil)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let lot {
                VStack(alignment: .leading, spacing: 10) {
                    if !stateShownAbove { stateLine(lot) } else if let venueName { venueMark(venueName) }
                    if let engagement, !engagement.isEmpty { figures(engagement) }
                    if let finish { finishLine(finish) }
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .nukeSurface()
                .padding(.horizontal, 16)
                .padding(.vertical, NukeSpace.sm)
                .accessibilityIdentifier("vehicle.market")
            }
            // The seller is a row of its own, on the page and not inside the card's glass: glass laid on glass
            // draws as a flat disc, and the bubble is the same glass as the action bar.
            if let seller {
                sellerLine(seller)
                    .padding(.horizontal, NukeSpace.lg)
                    .padding(.vertical, NukeSpace.sm)
            }
        }
        .task(id: vehicleId) {
            await load()
            await keepCurrent()
        }
        .task(id: refreshKey) {
            // The first value is the load above; a later one is a live update the screen heard.
            guard loaded else { return }
            await refreshLot(maxAge: 5)
        }
    }

    // Live · time left · the bid, and the venue's mark once at the trailing edge.
    private func stateLine(_ lot: LiveAuction) -> some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Circle().fill(.red).frame(width: 8, height: 8)
                        .opacity(Int(ctx.date.timeIntervalSinceReferenceDate) % 2 == 0 ? 1 : 0.35)
                    Text("LIVE").font(.caption2.weight(.heavy)).foregroundStyle(.red)
                    if let ends = lot.endsAtDate {
                        // Red always, the same pill as the Explore card's clock.
                        NukePill(text: VehicleLiveBanner.countdown(ends, now: ServerClock.now(ctx.date)), icon: "clock",
                                 textColor: Color.red)
                            .accessibilityIdentifier("vehicle.market.countdown")
                    }
                    Spacer(minLength: 8)
                    if let venueName { venueMark(venueName) }
                }
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    // The card's own words for a lot with no bid recorded (ExplorePriceRail).
                    Text(NukeDisplay.money(lot.currentBid) ?? "No bids yet")
                        .font(.title3.weight(.bold)).monospacedDigit()
                        .foregroundStyle(NukeDisplay.money(lot.currentBid) == nil ? Color.secondary : Color.primary)
                        .lineLimit(1).minimumScaleFactor(0.7)
                        .accessibilityIdentifier("vehicle.market.bid")
                    if NukeDisplay.money(lot.currentBid) != nil {
                        Text("current bid").font(.caption).foregroundStyle(.secondary)
                    }
                    if lot.noReserve { Text("No reserve").font(.caption.weight(.semibold)).foregroundStyle(.secondary) }
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("vehicle.market.state")
    }

    @ViewBuilder private func venueMark(_ name: String) -> some View {
        if let url = VehicleFirstScreen.sourceMarkURL(label: name) {
            NukeSourceLogo(url: url, name: name, height: 22, plainFallback: true)
                .font(.caption.weight(.semibold))
                .accessibilityIdentifier("vehicle.market.venue")
        } else {
            Text(name).font(.caption.weight(.semibold)).accessibilityIdentifier("vehicle.market.venue")
        }
    }

    // The lot's own counts, each a cell; the clock they were read at underneath.
    private func figures(_ e: CardLotEngagement) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 0) {
                if let views = e.views { cell("Views", views.formatted(), nil) }
                ForEach(Self.figureCells(e, stateSaysNoBids: !stateShownAbove && lot?.currentBid == nil)) { c in
                    cell(c.label, c.value, c.sub)
                }
            }
            if let read = ProfileClock.date(e.pageReadAt ?? e.threadReadAt) {
                Text("Read from the listing \(read.formatted(.relative(presentation: .named)))")
                    .font(.caption2).foregroundStyle(.tertiary)
            }
        }
        .accessibilityIdentifier("vehicle.market.figures")
    }

    /// The lot's cells, less the two that would repeat the state line: with "No bids yet" printed above and the
    /// thread agreeing (no bid read), "Bids 0" and "Bidders 0" say it again.
    /// A cell its reader has nothing for (the card's dash) is not drawn here at all.
    static func figureCells(_ e: CardLotEngagement, stateSaysNoBids: Bool) -> [CardLotEngagement.Cell] {
        let read = e.cells.filter { $0.value != "–" }
        guard stateSaysNoBids, e.bids == 0 else { return read }
        return read.filter { $0.key != "bids" && $0.key != "bidders" }
    }

    private func cell(_ label: String, _ value: String, _ sub: String?) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value).font(.subheadline.weight(.semibold)).monospacedDigit()
            Text(label).font(.caption2).foregroundStyle(.secondary)
            if let sub { Text(sub).font(.caption2).foregroundStyle(.tertiary).lineLimit(1).minimumScaleFactor(0.8) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func finishLine(_ drawn: MarketFinish) -> some View {
        let f = drawn.estimate
        let money: (Double) -> String = { $0.formatted(.currency(code: "USD").precision(.fractionLength(0))) }
        return VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text("Estimated finish").font(.caption).foregroundStyle(.secondary)
                Text(money(f.estimate)).font(.subheadline.weight(.semibold)).monospacedDigit()
                Text("\(money(f.low)) to \(money(f.high))").font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
            if let sentence = NukeDisplay.text(f.sentence) {
                Text(sentence).font(.caption2).foregroundStyle(.tertiary)
            }
            if !drawn.boundToListing {
                // The heat sheet's own words for the vehicle-keyed estimate (ExplorePriceRail).
                Text("Vehicle-level estimate; its match to this auction is unconfirmed.")
                    .font(.caption2).foregroundStyle(.tertiary)
                    .accessibilityIdentifier("vehicle.market.finish.unbound")
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("vehicle.market.finish")
    }

    // The seller: a glass bubble, the handle, their recorded sales. The line opens the actor's page.
    @ViewBuilder private func sellerLine(_ s: Seller) -> some View {
        let row = HStack(spacing: 12) {
            VehicleSellerBubble(handle: s.handle, avatar: s.avatar)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("@" + s.handle).font(.subheadline.weight(.semibold)).lineLimit(1)
                    Text("Seller").font(.caption).foregroundStyle(.secondary).layoutPriority(1)
                }
                if let words = Self.sellerWords(record: s.record, selling: s.selling) {
                    // One line, whole: the line is short by rule, and shrinks before it would wrap or cut.
                    Text(words).font(.caption).foregroundStyle(.secondary)
                        .lineLimit(1).minimumScaleFactor(0.7)
                        .accessibilityIdentifier("vehicle.market.seller.record")
                }
            }
            Spacer(minLength: 4)
            if s.route != nil { Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary) }
        }
        .contentShape(Rectangle())
        if let route = s.route {
            NavigationLink { ActorProfileView(route: route) } label: { row }
                .buttonStyle(.plain)
                .accessibilityIdentifier("vehicle.market.seller")
        } else {
            row.accessibilityIdentifier("vehicle.market.seller")
        }
    }

    private func load() async {
        heldLot = nil; engagement = nil; heldFinish = nil; seller = nil; loaded = false
        async let board = try? LiveBoard.fetch(maxAge: 30)
        async let who = Self.readSeller(vehicleId: vehicleId)
        let open = (await board)?.open(at: ServerClock.now())
            .first { $0.id.caseInsensitiveCompare(vehicleId) == .orderedSame }
        guard !Task.isCancelled else { return }
        heldLot = open
        seller = await who
        checkedAt = ServerClock.now()
        loaded = true
        report()
        if let open { await readFigures(for: open) }
        // The fuller selling measure takes a second or more; the block is already drawn when it lands.
        if let route = seller?.route, let selling = await Self.readSelling(route), !Task.isCancelled {
            seller?.selling = selling
        }
    }

    private func report() {
        onState(lot != nil, venueName, VehicleScreenRules.utcDay(lot?.listedAtDate))
    }

    /// How old the lot's counts may be on this screen. The shared reader keeps a row for an hour for the cards;
    /// a screen following a live lot asks for one no older than its own refresh.
    static let liveFiguresMaxAge: TimeInterval = 25

    /// The lot's counts and its estimate, for the lot as just read. The counts carry their own read clock
    /// (page_read_at), which is what the block prints.
    private func readFigures(for open: LiveAuction, estimate wanted: Bool = true) async {
        async let e = CardEngagementReads.row(UUID(uuidString: vehicleId), maxAge: Self.liveFiguresMaxAge)
        if wanted {
            async let f = Self.readFinish(for: open)
            let estimate = await f
            guard !Task.isCancelled else { return }
            heldFinish = estimate
            finishReadAt = ServerClock.now()
        }
        let figures = await e
        guard !Task.isCancelled else { return }
        if let figures { engagement = figures }
        checkedAt = ServerClock.now()
    }

    /// The estimate for this lot: the listing-bound reader's when the lot's link is one it reads and it holds
    /// one, else the vehicle-keyed board's (marked as not bound to the listing).
    static func readFinish(for open: LiveAuction) async -> MarketFinish? {
        // No estimate is current for a lot with no bid: nothing to ask for.
        guard let bid = open.currentBid, bid.isFinite, bid > 0 else { return nil }
        async let board = FinishBoard.fetch()
        var episode: FinishEstimate?
        if let url = open.listingUrl, EpisodeFinish.canonicalListing(url) != nil {
            episode = (try? await EpisodeFinish.read(vehicleId: open.id, listingURL: url))?.estimate
        }
        let vehicleLevel = (await board)?.currentEstimate(for: open.id, bid: bid)
        return VehicleScreenRules.finishToDraw(episode: episode, vehicleLevel: vehicleLevel, bid: bid, now: ServerClock.now())
    }

    /// For a car opened with an open lot: read it again every half minute and at its recorded end, so a new bid,
    /// a moved end or a close reaches the block (and the screen's own state) without the screen being reopened.
    /// The board can record a late-bid extension after the old end has passed, so the reads go on for ten minutes
    /// after the lot was last seen open; a lot that reappears is drawn as open again.
    private func keepCurrent() async {
        guard heldLot != nil else { return }
        var lastOpen = ServerClock.now()
        while !Task.isCancelled {
            let now = ServerClock.now()
            if lot != nil { lastOpen = now } else if now.timeIntervalSince(lastOpen) > 600 { return }
            let untilEnd = lot?.endsAtDate.map { $0.timeIntervalSince(now) + 1 } ?? 30
            try? await Task.sleep(for: .seconds(min(30, max(1, untilEnd))))
            guard !Task.isCancelled else { return }
            await refreshLot(maxAge: 10)
        }
    }

    /// Reads the board again. A board that answers without this car as an open lot closes the block's lot; a
    /// read that fails keeps the snapshot, whose open state is still decided by the clock when drawn.
    private func refreshLot(maxAge: TimeInterval) async {
        let board = try? await LiveBoard.fetch(maxAge: maxAge)
        guard !Task.isCancelled else { return }
        let now = ServerClock.now()
        if let board {
            let open = board.open(at: now).first { $0.id.caseInsensitiveCompare(vehicleId) == .orderedSame }
            let changed = open?.currentBid != heldLot?.currentBid || open?.endsAtDate != heldLot?.endsAtDate
            heldLot = open
            if open == nil { heldFinish = nil }
            checkedAt = now
            report()
            // A new bid or end reads the figures again; so does an estimate that has gone stale at the same bid,
            // at most every two minutes.
            let stale = finish == nil && (open?.currentBid ?? 0) > 0 && now.timeIntervalSince(finishReadAt) > 120
            // The counts (bids, bidders, comments, watchers) move without the bid moving: read on every pass.
            if let open { await readFigures(for: open, estimate: changed || stale) }
        } else {
            checkedAt = now
            report()
        }
    }

    /// The Bring a Trailer seller handle the record carries, the identity it opens, and its recorded sales.
    static func readSeller(vehicleId: String) async -> Seller? {
        struct Row: Decodable { let bat_seller: String? }
        struct Identity: Decodable { let id: String; let handle: String }
        struct Claim: Decodable { let claimed_by_user_id: String? }
        struct Profile: Decodable { let avatar_url: String? }
        guard let rows: [Row] = try? await SupabaseService.client.from("vehicles").select("bat_seller")
                .eq("id", value: vehicleId).limit(1).execute().value,
              let handle = NukeDisplay.text(rows.first?.bat_seller) else { return nil }
        // The identity read counts every case variant, so any one variant's row opens the same measures.
        let spellings = handle == handle.lowercased() ? [handle] : [handle, handle.lowercased()]
        async let ids: [Identity]? = try? SupabaseService.client.from("external_identities")
            .select("id,handle").eq("platform", value: "bat").in("handle", values: spellings)
            .limit(2).execute().value
        // Sold bat_listings rows only: a count when it has one, never the seller's whole record.
        async let stats: [SellerRecord]? = try? SupabaseService.client
            .rpc("get_seller_stats", params: ["p_handle": handle]).execute().value
        let identity = (await ids).flatMap { found in found.first(where: { $0.handle == handle }) ?? found.first }
        var out = Seller(handle: handle,
                         route: identity.map { ActorRoute(kind: "identity", id: $0.id, name: "@" + handle) },
                         avatar: nil, record: (await stats)?.first)
        // A claimed identity has a Nuke profile; its picture, when it has one, fills the bubble. Its own reads, so
        // a refusal here never costs the seller line its door.
        if let identity,
           let claims: [Claim] = try? await SupabaseService.client.from("external_identities")
               .select("claimed_by_user_id").eq("id", value: identity.id).limit(1).execute().value,
           let user = claims.first?.claimed_by_user_id,
           let profiles: [Profile] = try? await SupabaseService.client.from("profiles").select("avatar_url")
               .eq("id", value: user).limit(1).execute().value,
           let raw = NukeDisplay.text(profiles.first?.avatar_url) {
            out.avatar = URL(string: raw)
        }
        return out
    }

    /// The "Selling" measures of the actor read for the seller's identity (auction_events_canonical), the same
    /// document the seller row opens. Nil when the read fails or carries no such section.
    static func readSelling(_ route: ActorRoute) async -> ProfileSection.Measures? {
        guard let read = try? await ActorRead.fetch(kind: route.kind, id: route.id) else { return nil }
        for section in read.sections {
            if case .measures(let m) = section, m.title == "Selling" { return m }
        }
        return nil
    }
}

/// The seller's bubble: Liquid Glass, the same surface as the action bar. Their picture when a profile has one,
/// set inside the glass so its rim shows; else their initials on the glass.
struct VehicleSellerBubble: View {
    let handle: String
    var avatar: URL?
    var size: CGFloat = 44

    var body: some View {
        ZStack {
            if let avatar {
                CachedAsyncImage(url: avatar, maxPixel: 160) { image in
                    image.resizable().scaledToFill()
                } placeholder: { initials }
                .frame(width: size - 6, height: size - 6)
                .clipShape(Circle())
            } else {
                initials
            }
        }
        .frame(width: size, height: size)
        .glassEffect(.regular.interactive(), in: .circle)
        .accessibilityHidden(true)
    }

    private var initials: some View {
        Text(VehicleScreenRules.initials(handle))
            .font(.system(.footnote, design: .rounded, weight: .semibold))
            .foregroundStyle(.primary)
    }
}

// MARK: The buyer's next step

/// On a car that is on offer and is not the viewer's: the inspection the buying plan orders. It opens the
/// existing plan (listing_work_plan_read), where ordering is an explicit Sign that calls request_inspection.
/// Nothing is ordered from this row. Transport has no table or writer yet (v_schema_atlas, 2026-12-04), so
/// no transport entry is drawn.
struct VehicleBuyerNextStep: View {
    let vehicleId: String

    var body: some View {
        NavigationLink { WorkPlanEstimateView(vehicleId: vehicleId) } label: {
            HStack(spacing: 10) {
                Image(systemName: "checklist").font(.body.weight(.medium))
                VStack(alignment: .leading, spacing: 1) {
                    Text("Have it inspected").font(.subheadline.weight(.semibold))
                    Text("See what a pre-purchase inspection would check, then order one.")
                        .font(.caption).foregroundStyle(.secondary)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary)
            }
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.glass)
        .buttonBorderShape(.roundedRectangle(radius: 16))
        .padding(.horizontal, NukeSpace.lg)
        .padding(.vertical, NukeSpace.sm)
        .accessibilityIdentifier("vehicle.buyer.inspect")
    }
}
