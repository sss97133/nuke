// VehicleMarketBlock.swift — where the car stands on the market, on the vehicle screen.
//
// Owner, 2026-12-04, on a live Bring a Trailer lot opened from Browse: the venue row said the venue twice (its
// logo and "Listed on Bring a Trailer"), gave the seller no room, and nothing on the screen said the car was live.
// This block states the car's market state first (a live lot: live, time left, the bid), draws the venue as its
// logo once, prints the lot's measured engagement with the clock it was read at, and gives the seller a line of
// their own with their recorded sales. Every figure comes from a reader the app already had:
//   market_pulse_live (LiveBoard)      the open lot: bid, end
//   card_lot_engagement                bids, bidders, comments, views, watchers, and page_read_at
//   live_finish_estimates (FinishBoard) the finish estimate, only while it is current for this bid
//   get_seller_stats                   the seller handle's recorded sales
// A figure its reader does not return is not drawn. get_platform_vehicle_stats is not read: on 2026-12-04 it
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

    /// The dated past events: the reader's days, less the open lot's own listing event while the lot is live
    /// (the latest day that holds one). A day left with no event is dropped.
    static func pastDays(_ days: [ProfileSection.TimelineDay], live: Bool) -> [ProfileSection.TimelineDay] {
        guard live,
              let at = days.indices.filter({ (days[$0].kinds[liveEpisodeKind] ?? 0) > 0 })
                  .max(by: { days[$0].day < days[$1].day })
        else { return days }
        var out = days
        var kinds = out[at].kinds
        let left = (kinds[liveEpisodeKind] ?? 0) - 1
        kinds[liveEpisodeKind] = left > 0 ? left : nil
        if kinds.isEmpty { out.remove(at: at) } else { out[at] = ProfileSection.TimelineDay(day: out[at].day, kinds: kinds) }
        return out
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

/// One row of get_seller_stats: a Bring a Trailer handle's recorded sales.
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
    /// Reports whether an open lot was found (so the screen keeps its event out of the past-events list) and
    /// the venue this block drew (so no other row names it again).
    var onState: (_ live: Bool, _ venue: String?) -> Void = { _, _ in }

    @State private var lot: LiveAuction?
    @State private var engagement: CardLotEngagement?
    @State private var finish: FinishEstimate?
    @State private var seller: Seller?
    @State private var loaded = false

    struct Seller: Equatable {
        let handle: String
        let route: ActorRoute?
        var avatar: URL?
        /// The handle's row from get_seller_stats; nil when the read failed, which is not "no sales".
        var record: SellerRecord?
    }

    /// The words under the handle: the measured record, "no sale on record" when the reader answered with none,
    /// and nothing when the reader did not answer.
    static func sellerWords(_ record: SellerRecord?) -> String? {
        guard let record else { return nil }
        return VehicleScreenRules.sellerLine(record) ?? "No sale on record"
    }

    /// The venue of the open lot. A car that is not on offer gets no venue mark here: its sale price line
    /// already carries the venue's mark.
    private var venueName: String? {
        guard let lot else { return nil }
        return VehicleScreenRules.venueName(listingURL: lot.listingUrl) ?? (seller != nil ? "Bring a Trailer" : nil)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if lot != nil || seller != nil {
                VStack(alignment: .leading, spacing: 10) {
                    if let lot, !stateShownAbove { stateLine(lot) } else if let venueName { venueMark(venueName) }
                    if let engagement, lot != nil, !engagement.isEmpty { figures(engagement) }
                    if let finish { finishLine(finish) }
                    if let seller {
                        if lot != nil || engagement != nil { Divider() }
                        sellerLine(seller)
                    }
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .nukeSurface()
                .padding(.horizontal, 16)
                .padding(.vertical, NukeSpace.sm)
                .accessibilityIdentifier("vehicle.market")
            }
        }
        .task(id: vehicleId) { await load() }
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

    private func finishLine(_ f: FinishEstimate) -> some View {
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
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("vehicle.market.finish")
    }

    // The seller: a glass bubble, the handle, their recorded sales. The line opens the actor's page.
    @ViewBuilder private func sellerLine(_ s: Seller) -> some View {
        let row = HStack(spacing: 10) {
            VehicleSellerBubble(handle: s.handle, avatar: s.avatar)
            VStack(alignment: .leading, spacing: 1) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("@" + s.handle).font(.subheadline.weight(.semibold)).lineLimit(1)
                    Text("Seller").font(.caption).foregroundStyle(.secondary)
                }
                if let words = Self.sellerWords(s.record) {
                    Text(words).font(.caption).foregroundStyle(.secondary).lineLimit(2)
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
        lot = nil; engagement = nil; finish = nil; seller = nil
        async let board = try? LiveBoard.fetch(maxAge: 30)
        async let who = Self.readSeller(vehicleId: vehicleId)
        let open = (await board)?.open(at: ServerClock.now())
            .first { $0.id.caseInsensitiveCompare(vehicleId) == .orderedSame }
        guard !Task.isCancelled else { return }
        lot = open
        seller = await who
        loaded = true
        onState(open != nil, venueName)
        guard let open else { return }
        async let e = CardEngagementReads.row(UUID(uuidString: vehicleId))
        async let f = FinishBoard.fetch()
        engagement = await e
        finish = (await f)?.currentEstimate(for: open.id, bid: open.currentBid)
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
}

/// The seller's bubble: their picture when a profile has one, else their initials, on glass.
struct VehicleSellerBubble: View {
    let handle: String
    var avatar: URL?
    var size: CGFloat = 36

    var body: some View {
        ZStack {
            if let avatar {
                CachedAsyncImage(url: avatar, maxPixel: 120) { image in
                    image.resizable().scaledToFill()
                } placeholder: { initials }
                .frame(width: size, height: size)
                .clipShape(Circle())
            } else {
                initials
            }
        }
        .frame(width: size, height: size)
        .glassEffect(.regular, in: .circle)
        .accessibilityHidden(true)
    }

    private var initials: some View {
        Text(VehicleScreenRules.initials(handle))
            .font(.system(.caption, design: .rounded, weight: .semibold))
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
