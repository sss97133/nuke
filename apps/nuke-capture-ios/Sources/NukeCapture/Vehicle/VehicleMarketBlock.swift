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
    static func finishToDraw(episode: FinishEstimate?, episodeAnalogs: [FinishAnalog] = [], vehicleLevel: FinishEstimate?,
                             bid: Double?, now: Date) -> MarketFinish? {
        if let bound = currentFinish(episode, bid: bid, now: now) {
            return MarketFinish(estimate: bound, boundToListing: true, analogs: episodeAnalogs)
        }
        return currentFinish(vehicleLevel, bid: bid, now: now).map { MarketFinish(estimate: $0, boundToListing: false) }
    }

    /// "2026-11-22" as "Nov 22, 2026", read and printed on the UTC calendar the reader declares for a run day.
    static func runDayText(_ day: String?) -> String? {
        guard let day, let n = dayNumber(day) else { return nil }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC") ?? .gmt
        f.dateFormat = "MMM d, yyyy"
        return f.string(from: Date(timeIntervalSince1970: Double(n) * 86_400))
    }

    /// The existing header's words for the auction form the reader qualified (masthead.header_form). The forms
    /// are day-precision and carry no bid: no live mark, no clock in seconds, no price. An ambiguous selection
    /// names no appearance, auctioneer or day. A form this build does not know draws nothing.
    static func auctionHeaderLine(_ form: AuctionHeaderForm?) -> AuctionHeaderLine? {
        guard let form else { return nil }
        let state: String
        switch form.form {
        case "auction_acquisition": state = "Advertised for auction"
        case "auction_day": state = "Auction day"
        case "auction_awaiting_result": state = "Result not reported"
        case "auction_result_context":
            switch form.item("auction_state")?.state?.result_kind {
            case "reported_sale": state = "Reported sold"
            case "reported_unsuccessful": state = "Reported not sold"
            case "continued_offer": state = "Offer continues"
            case "cancelled": state = "Cancelled"
            default: state = "Result not established"
            }
        case "auction_context": state = "Current offer not established"
        case "appearance_selection":
            let n = form.item("appearance")?.candidates.count ?? 0
            return AuctionHeaderLine(state: n >= 2 ? "\(n) auction appearances on record" : "Several auction appearances on record")
        default: return nil
        }
        let who = form.item("auctioneer")?.auctioneer
        let when = form.item("schedule")?.schedule
        var parts: [String] = []
        if let lot = NukeDisplay.text(when?.lot) { parts.append("Lot \(lot)") }
        if let day = runDayText(when?.run_on) { parts.append(day) }
        if form.form == "auction_acquisition", let days = when?.days_until, days > 0 {
            parts.append(days == 1 ? "in 1 day" : "in \(days) days")
        }
        return AuctionHeaderLine(state: state, auctioneer: NukeDisplay.text(who?.name),
                                 logo: NukeDisplay.text(who?.logo_url).flatMap { URL(string: $0) },
                                 organizationId: NukeDisplay.text(who?.organization_id),
                                 schedule: parts.isEmpty ? nil : parts.joined(separator: " · "))
    }

    /// The equally ranked appearances of an ambiguous selection, one row each, in the reader's order. A row's
    /// door is that appearance's own inventory action (its auctioneer's page, where the source inventory is);
    /// its source page is the fallback. None is ranked above another and none is chosen.
    static func appearanceRows(_ form: AuctionHeaderForm?) -> [AuctionAppearanceRow] {
        guard let form, form.form == "appearance_selection" else { return [] }
        return (form.item("appearance")?.candidates ?? []).enumerated().map { index, c in
            // `/org/<id>#source-inventory`: the organization the action names, else the candidate's own.
            let routed: String? = c.action?.kind == "sale_inventory"
                ? NukeDisplay.text(c.action?.route).flatMap { route in
                    route.hasPrefix("/org/") ? String(route.dropFirst(5).prefix { $0 != "#" && $0 != "/" && $0 != "?" }) : nil
                }
                : nil
            let org = [routed, NukeDisplay.text(c.source_organization_id)].compactMap { $0 }
                .first { UUID(uuidString: $0) != nil }
            let source = NukeDisplay.text(c.source_url).flatMap { URL(string: $0) }
                .flatMap { ["http", "https"].contains($0.scheme?.lowercased() ?? "") ? $0 : nil }
            let detail = [NukeDisplay.text(c.source_listing_id).map { "Listing \($0)" }, source?.host()]
                .compactMap { $0 }.joined(separator: " · ")
            return AuctionAppearanceRow(id: NukeDisplay.text(c.event_id) ?? "candidate-\(index)",
                                        title: runDayText(c.run_on) ?? "Run day not recorded",
                                        detail: detail.isEmpty ? nil : detail,
                                        inventory: org.map { ActorRoute(kind: "organization", id: $0.lowercased(), name: nil) },
                                        source: source)
        }
    }

    /// The banner's one door for the reader's auction form: the auctioneer's page for a chosen appearance, the
    /// list of appearances for an ambiguous selection. An ambiguous selection never opens one auctioneer.
    static func auctionBannerDoor(_ form: AuctionHeaderForm?) -> AuctionBannerDoor {
        guard let form, let line = auctionHeaderLine(form) else { return .none }
        if form.form == "appearance_selection" {
            let rows = appearanceRows(form)
            return rows.isEmpty ? .none : .appearances(rows)
        }
        guard let id = line.organizationId else { return .none }
        return .auctioneer(ActorRoute(kind: "organization", id: id.lowercased(), name: line.auctioneer))
    }

    /// An empty board ends an ordinary read. Opening a lot at its scheduled
    /// close is different. Allow the same bounded retries as a failed read.
    static let marketRetryWaits: [TimeInterval] = [2, 5, 10, 20, 30]
    static func marketFollowStep(_ outcome: MarketBoardOutcome, retries: Int, checkingClose: Bool = false) -> MarketFollowStep {
        switch outcome {
        case .open: return .follow
        case .noOpenLot where !checkingClose: return .rest
        case .failed, .noOpenLot: return marketRetryWaits.indices.contains(retries) ? .retry(after: marketRetryWaits[retries]) : .rest
        }
    }

    /// Apply a later bid to the same listing before checking its end, just
    /// as Market does. A receipt can never put a missing lot on the board.
    static func openLot(vehicleId: String, on board: LiveBoard, opening: MarketLotRoute?,
                        reports: [MarketTape.Receipt], now: Date) -> MarketWindow.Entry? {
        guard let lot = board.auctions.first(where: { $0.id.caseInsensitiveCompare(vehicleId) == .orderedSame })
        else { return nil }
        let updated = MarketTape.reconcile([lot], reports: opening?.matches(lot) == true ? reports : [], at: now)
        guard let open = LiveBoard.open(updated.lots, at: now).first, let end = open.endsAtDate else { return nil }
        return .init(id: open.id, lot: open, time: end, receipt: nil, standing: updated.applied[open.id])
    }

    /// The roster check behind the form, as a table row: the day the auctioneer's roster was last checked and
    /// whether the reader asks for a recheck. Nil when the form carries no check clock.
    static func auctionRosterRow(_ form: AuctionHeaderForm?) -> (value: String, sub: String?)? {
        guard let form, form.form != "appearance_selection",
              let day = ProfileClock.day(form.evidence?.roster_checked_at) else { return nil }
        let sub: String?
        switch form.item("auction_state")?.state?.freshness {
        case "recheck_required": sub = "recheck required"
        case "current_roster": sub = "current roster"
        default: sub = nil
        }
        return (day, sub)
    }

    /// The door behind the estimate row, chosen by the estimate's grain: a listing-bound estimate opens its own
    /// analogs and never the vehicle-keyed ones; a vehicle-level estimate opens the heat sheet's reading.
    static func finishEvidence(_ finish: MarketFinish) -> FinishEvidence {
        finish.boundToListing ? .listingBound(analogs: finish.analogs) : .vehicleLevel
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
struct MarketFinish: Equatable, Identifiable {
    let estimate: FinishEstimate
    let boundToListing: Bool
    /// The comparable finishes the listing-bound reader returned with its estimate; empty for the vehicle-level one.
    var analogs: [FinishAnalog] = []
    var id: String { "\(boundToListing)|\(estimate.estimate)|\(estimate.low)|\(estimate.high)" }
}

/// The header's words for a reader-qualified auction form: the reported state, the auctioneer and the run day.
struct AuctionHeaderLine: Equatable {
    let state: String
    var auctioneer: String? = nil
    var logo: URL? = nil
    var organizationId: String? = nil
    var schedule: String? = nil
}

/// One equally ranked appearance in the banner's list, with its own door.
struct AuctionAppearanceRow: Equatable, Identifiable {
    let id: String
    let title: String
    var detail: String? = nil
    /// The appearance's inventory action: its auctioneer's page.
    var inventory: ActorRoute? = nil
    /// The appearance's source page, opened when it carries no inventory action.
    var source: URL? = nil
}

/// The one door behind the reader-driven auction banner.
enum AuctionBannerDoor: Equatable {
    case auctioneer(ActorRoute)
    case appearances([AuctionAppearanceRow])
    case none
}

/// How a read of the live board for one car came back. A failure is not an answer.
enum MarketBoardOutcome: Equatable { case failed, noOpenLot, open }
enum MarketFollowStep: Equatable { case retry(after: TimeInterval), follow, rest }

/// What the estimate row opens: the evidence at the estimate's own grain.
enum FinishEvidence: Equatable {
    /// The listing's own estimate: its grade, comparable cutoff and the analogs that reader returned.
    case listingBound(analogs: [FinishAnalog])
    /// The vehicle-keyed estimate: the heat sheet, which says its match to this auction is unconfirmed.
    case vehicleLevel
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

// MARK: The market read

/// The rules and reads the market items share. The items are drawn by the screen's existing header (the live
/// banner) and its record table: there is no market card.
enum VehicleMarketBlock {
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

    /// The lot's thread and page cells, less the two that would repeat the banner: with "No bids yet" printed
    /// above and the thread agreeing (no bid read), "Bids 0" and "Bidders 0" say it again.
    /// A cell its reader has nothing for (the card's dash) is not drawn here at all.
    static func figureCells(_ e: CardLotEngagement, stateSaysNoBids: Bool) -> [CardLotEngagement.Cell] {
        let read = e.cells.filter { $0.value != "–" }
        guard stateSaysNoBids, e.bids == 0 else { return read }
        return read.filter { $0.key != "bids" && $0.key != "bidders" }
    }

    /// The lot's counts as rows of the record table, in reading order: views first, then the cells above.
    static func itemRows(_ e: CardLotEngagement?, stateSaysNoBids: Bool) -> [CardLotEngagement.Cell] {
        guard let e, !e.isEmpty else { return [] }
        let views = e.views.map { [CardLotEngagement.Cell(key: "views", label: "Views", value: $0.formatted(), sub: nil)] } ?? []
        return views + figureCells(e, stateSaysNoBids: stateSaysNoBids)
    }

    /// How old the lot's counts may be on this screen. The shared reader keeps a row for an hour for the cards;
    /// a screen following a live lot asks for one no older than its own refresh.
    static let liveFiguresMaxAge: TimeInterval = 25

    /// The estimate for this lot: the listing-bound reader's when the lot's link is one it reads and it holds
    /// one, else the vehicle-keyed board's (marked as not bound to the listing).
    static func readFinish(for open: LiveAuction) async -> MarketFinish? {
        // No estimate is current for a lot with no bid: nothing to ask for.
        guard open.currency == "USD", let bid = open.currentBid, bid.isFinite, bid > 0 else { return nil }
        async let board = FinishBoard.fetch()
        var episode: EpisodeFinish?
        if let url = open.listingUrl, EpisodeFinish.canonicalListing(url) != nil {
            episode = try? await EpisodeFinish.read(vehicleId: open.id, listingURL: url)
        }
        let vehicleLevel = (await board)?.currentEstimate(for: open.id, bid: bid)
        return VehicleScreenRules.finishToDraw(episode: episode?.estimate, episodeAnalogs: episode?.analogs ?? [],
                                               vehicleLevel: vehicleLevel, bid: bid, now: ServerClock.now())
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
    /// document the seller row opens. Nil when the read fails or carries no such section. A read that fails is
    /// asked once more: the reader's first answer for an actor can fail where the next one succeeds, and the
    /// row would otherwise state a different measure for the same seller from one opening to the next.
    static func readSelling(_ route: ActorRoute) async -> ProfileSection.Measures? {
        var answer: ActorRead?
        for attempt in 0..<2 {
            do {
                answer = try await ActorRead.fetch(kind: route.kind, id: route.id)
                break
            } catch {
                guard attempt == 0, !Task.isCancelled else { return nil }
                try? await Task.sleep(for: .seconds(1))
            }
        }
        guard let read = answer else { return nil }
        for section in read.sections {
            if case .measures(let m) = section, m.title == "Selling" { return m }
        }
        return nil
    }
}

/// Where the car stands on the market, read once for the vehicle screen and kept current: the open lot, its
/// counts, its estimate and the seller. The screen's header and record table draw from this one holder.
@MainActor @Observable final class VehicleMarketRead {
    typealias Seller = VehicleMarketBlock.Seller

    private(set) var heldReport: MarketWindow.Entry?
    private var heldLot: LiveAuction? { heldReport?.lot }
    private(set) var engagement: CardLotEngagement?
    private(set) var heldFinish: MarketFinish?
    private(set) var seller: Seller?
    private(set) var loaded = false
    /// The clock the read was last checked at; moving it redraws its views so the checks below run again.
    private(set) var checkedAt = ServerClock.now()
    @ObservationIgnored private var finishReadAt = Date.distantPast
    @ObservationIgnored private var vehicleId = ""
    @ObservationIgnored private var opening: MarketLotRoute?
    @ObservationIgnored private var refreshing = false
    private var checkingClose: Bool { opening?.nearClose(at: ServerClock.now(), current: heldLot) == true }

    /// The lot, while its end is still ahead of the clock.
    var lot: LiveAuction? {
        guard let heldLot, VehicleScreenRules.lotIsOpen(endsAt: heldLot.endsAtDate, now: max(checkedAt, ServerClock.now())) else { return nil }
        return heldLot
    }
    /// The estimate, while it is recent and was made at the bid shown.
    var finish: MarketFinish? {
        guard let heldFinish, let lot, lot.currency == "USD",
              VehicleScreenRules.currentFinish(heldFinish.estimate, bid: lot.currentBid, now: max(checkedAt, ServerClock.now())) != nil
        else { return nil }
        return heldFinish
    }
    /// The venue of the open lot. A car that is not on offer gets no venue mark: its sale price line already
    /// carries the venue's mark.
    var venueName: String? {
        guard let lot else { return nil }
        return VehicleScreenRules.venueName(listingURL: lot.listingUrl) ?? (seller != nil ? "Bring a Trailer" : nil)
    }
    /// The day the open lot was listed: the one listing event that is not a past event.
    var listedDay: String? { VehicleScreenRules.utcDay(lot?.listedAtDate) }

    /// Reads the car's market state, then keeps it current until the task is cancelled.
    func follow(_ vehicleId: String, opening: MarketLotRoute? = nil) async {
        self.opening = opening?.id == UUID(uuidString: vehicleId) ? opening : nil
        var outcome = await load(vehicleId)
        // A first read that failed is not "no open lot": it is asked again after a wait, a bounded number of
        // times, until the board answers. The task is cancelled when the screen goes away, which ends this.
        var retries = 0
        while !Task.isCancelled, case .retry(let wait) = VehicleScreenRules.marketFollowStep(outcome, retries: retries, checkingClose: checkingClose) {
            try? await Task.sleep(for: .seconds(wait))
            guard !Task.isCancelled else { return }
            retries += 1
            let read = await readBoard(maxAge: 0)
            guard !Task.isCancelled else { return }
            outcome = read.outcome
            if case .open(let open) = read {
                heldReport = open
                checkedAt = ServerClock.now()
                await readFigures(for: open.lot)
            }
        }
        await keepCurrent()
    }

    private enum BoardRead {
        case failed, noOpenLot, open(MarketWindow.Entry)
        var outcome: MarketBoardOutcome {
            switch self { case .failed: .failed; case .noOpenLot: .noOpenLot; case .open: .open }
        }
    }

    /// The live board's answer for this car: its open lot, no open lot, or a read that did not answer.
    private func readBoard(maxAge: TimeInterval) async -> BoardRead {
        let closing = checkingClose
        async let tape = closing ? try? await MarketTape.fetch() : nil
        guard let board = try? await LiveBoard.fetch(maxAge: closing ? 0 : maxAge) else { return .failed }
        let reports = await tape?.bids.elements ?? []
        guard let open = VehicleScreenRules.openLot(vehicleId: vehicleId, on: board, opening: opening,
                                                     reports: reports, now: ServerClock.now())
        else { return .noOpenLot }
        return .open(open)
    }

    /// The screen heard of a live update for this car (its arbitrated pulse row): the lot is read again.
    func heard() async {
        guard loaded else { return }
        await refreshLot(maxAge: 5)
    }

    private func load(_ id: String) async -> MarketBoardOutcome {
        vehicleId = id
        heldReport = nil; engagement = nil; heldFinish = nil; seller = nil; loaded = false
        async let board = readBoard(maxAge: 30)
        async let who = VehicleMarketBlock.readSeller(vehicleId: id)
        let read = await board
        // Cancelled: nothing follows, whatever the read said.
        guard !Task.isCancelled else { return .noOpenLot }
        if case .open(let report) = read { heldReport = report }
        seller = await who
        checkedAt = ServerClock.now()
        loaded = true
        if let open = lot { await readFigures(for: open) }
        // The fuller selling measure takes a second or more; the row is already drawn when it lands.
        if let route = seller?.route, let selling = await VehicleMarketBlock.readSelling(route), !Task.isCancelled {
            seller?.selling = selling
        }
        return read.outcome
    }

    /// The lot's counts and its estimate, for the lot as just read. The counts carry their own read clock
    /// (page_read_at), which is what the table prints.
    private func readFigures(for open: LiveAuction, estimate wanted: Bool = true) async {
        async let e = CardEngagementReads.row(UUID(uuidString: vehicleId), maxAge: VehicleMarketBlock.liveFiguresMaxAge)
        if wanted {
            async let f = VehicleMarketBlock.readFinish(for: open)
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

    /// For a car opened with an open lot: read it again every half minute and at its recorded end, so a new bid,
    /// a moved end or a close reaches the header (and the screen's own state) without the screen being reopened.
    /// The board can record a late-bid extension after the old end has passed, so the reads go on for ten minutes
    /// after the lot was last seen open; a lot that reappears is drawn as open again.
    private func keepCurrent() async {
        guard heldLot != nil else { return }
        var lastOpen = ServerClock.now()
        while !Task.isCancelled {
            let now = ServerClock.now()
            if lot != nil { lastOpen = now } else if now.timeIntervalSince(lastOpen) > 600 { return }
            let untilEnd = lot?.endsAtDate.map { $0.timeIntervalSince(now) + 1 } ?? 30
            let interval: TimeInterval = checkingClose ? 15 : 30
            try? await Task.sleep(for: .seconds(min(interval, max(1, untilEnd))))
            guard !Task.isCancelled else { return }
            await refreshLot(maxAge: 10)
        }
    }

    /// Reads the board again. A board that answers without this car as an open lot closes the lot; a read that
    /// fails keeps the snapshot, whose open state is still decided by the clock when drawn.
    private func refreshLot(maxAge: TimeInterval) async {
        guard !refreshing else { return }
        refreshing = true
        defer { refreshing = false }
        let read = await readBoard(maxAge: maxAge)
        guard !Task.isCancelled else { return }
        let now = ServerClock.now()
        let report: MarketWindow.Entry?
        switch read {
        case .failed: checkedAt = now; return
        case .noOpenLot: report = nil
        case .open(let current): report = current
        }
        let open = report?.lot
        let changed = open?.currentBid != heldLot?.currentBid || open?.endsAtDate != heldLot?.endsAtDate ||
            open?.currency != heldLot?.currency || open?.listingUrl != heldLot?.listingUrl
        heldReport = report
        if changed || open == nil { heldFinish = nil }
        checkedAt = now
        // A new bid or end reads the figures again; so does an estimate that has gone stale at the same bid,
        // at most every two minutes.
        let stale = finish == nil && (open?.currentBid ?? 0) > 0 && now.timeIntervalSince(finishReadAt) > 120
        // The counts (bids, bidders, comments, watchers) move without the bid moving: read on every pass.
        if let open { await readFigures(for: open, estimate: changed || stale) }
    }
}

// MARK: The header's live form

/// The existing live banner's words for an open lot: live, the time left and the venue's mark once; under them
/// the bid, or the card's own words when none is recorded. Drawn inside the screen's banner strip, not a card.
struct VehicleLiveStateStrip: View {
    let bidText: String
    let bidKnown: Bool
    var bidLabel: String? = "current bid"
    let ends: Date?
    var noReserve = false
    var venueName: String?

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Circle().fill(.red).frame(width: 8, height: 8)
                        .opacity(Int(ctx.date.timeIntervalSinceReferenceDate) % 2 == 0 ? 1 : 0.35)
                    Text("LIVE").font(.caption2.weight(.heavy)).foregroundStyle(.red)
                    if let ends {
                        // Red always, the same pill as the Explore card's clock (d/h/m/s, never "2880:00").
                        NukePill(text: VehicleLiveBanner.countdown(ends, now: ServerClock.now(ctx.date)), icon: "clock",
                                 textColor: Color.red)
                            .accessibilityIdentifier("vehicle.market.countdown")
                    }
                    Spacer(minLength: 8)
                    if let venueName { VehicleVenueMark(name: venueName) }
                }
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(bidText)
                        .font(.title3.weight(.bold)).monospacedDigit()
                        .foregroundStyle(bidKnown ? Color.primary : Color.secondary)
                        .lineLimit(1).minimumScaleFactor(0.7)
                        .accessibilityIdentifier("vehicle.market.bid")
                    if bidKnown, let bidLabel { Text(bidLabel).font(.caption).foregroundStyle(.secondary) }
                    if noReserve { Text("No reserve").font(.caption.weight(.semibold)).foregroundStyle(.secondary) }
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("vehicle.market.state")
    }
}

/// A venue's mark where nuke.ag hosts one, its name otherwise: one or the other, never both.
struct VehicleVenueMark: View {
    let name: String

    var body: some View {
        if let url = VehicleFirstScreen.sourceMarkURL(label: name) {
            NukeSourceLogo(url: url, name: name, height: 22, plainFallback: true)
                .font(.caption.weight(.semibold))
                .accessibilityIdentifier("vehicle.market.venue")
        } else {
            Text(name).font(.caption.weight(.semibold)).accessibilityIdentifier("vehicle.market.venue")
        }
    }
}

// MARK: The record table's market rows

/// The open lot's measured items as rows of the existing record table: each count opens the listing it was read
/// from, the estimate opens the evidence for the estimate shown. The counts' read clock is printed once.
struct VehicleMarketRows: View {
    let lot: LiveAuction
    let engagement: CardLotEngagement?
    let finish: MarketFinish?
    /// The banner above printed "No bids yet": the table does not answer with "Bids 0".
    let bannerSaysNoBids: Bool
    @Environment(\.openURL) private var openURL
    @State private var finishOpen: MarketFinish?

    static func holdsRows(engagement: CardLotEngagement?, finish: MarketFinish?, bannerSaysNoBids: Bool) -> Bool {
        finish != nil || !VehicleMarketBlock.itemRows(engagement, stateSaysNoBids: bannerSaysNoBids).isEmpty
    }

    var body: some View {
        let rows = VehicleMarketBlock.itemRows(engagement, stateSaysNoBids: bannerSaysNoBids)
        let listing = lot.listingUrl.flatMap { URL(string: $0) }
        VStack(spacing: 0) {
        ForEach(rows) { row in
            RootedValueView(label: row.label, value: row.value, status: .attributed, decay: row.sub,
                            onDrill: listing.map { url in { openURL(url) } })
                .accessibilityIdentifier("vehicle.market.item.\(row.key)")
            Divider()
        }
        if !rows.isEmpty, let read = ProfileClock.date(engagement?.pageReadAt ?? engagement?.threadReadAt) {
            Text("Read from the listing \(read.formatted(.relative(presentation: .named)))")
                .font(.caption2).foregroundStyle(.tertiary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 6)
                .accessibilityIdentifier("vehicle.market.figures.read")
            Divider()
        }
        if let finish {
            let f = finish.estimate
            let money: (Double) -> String = { $0.formatted(.currency(code: "USD").precision(.fractionLength(0))) }
            RootedValueView(label: "Estimated finish", value: money(f.estimate), status: .projected,
                            decay: "\(money(f.low)) to \(money(f.high))", onDrill: { finishOpen = finish })
                .accessibilityIdentifier("vehicle.market.finish")
            if !finish.boundToListing {
                // The heat sheet's own words for the vehicle-keyed estimate (ExplorePriceRail).
                Text("Vehicle-level estimate; its match to this auction is unconfirmed.")
                    .font(.caption2).foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.bottom, 6)
                    .accessibilityIdentifier("vehicle.market.finish.unbound")
            }
            Divider()
        }
        }
        .sheet(item: $finishOpen) { shown in
            switch VehicleScreenRules.finishEvidence(shown) {
            case .listingBound(let analogs):
                HeatReadingSheet(lot: lot, heat: nil, finishEstimate: shown.estimate, now: ServerClock.now(),
                                 showsCurrentBid: false, listingBoundAnalogs: analogs)
            case .vehicleLevel:
                HeatReadingSheet(lot: lot, heat: nil, finishEstimate: shown.estimate, now: ServerClock.now(),
                                 showsCurrentBid: false)
            }
        }
    }
}

/// The seller: a glass bubble, the handle, their recorded sales. A row on the page at the head of the strip, not
/// inside a card's glass (glass laid on glass draws as a flat disc). The row opens the actor's page.
struct VehicleSellerRow: View {
    let seller: VehicleMarketBlock.Seller

    var body: some View {
        let s = seller
        let row = HStack(spacing: 12) {
            VehicleSellerBubble(handle: s.handle, avatar: s.avatar)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("@" + s.handle).font(.subheadline.weight(.semibold)).lineLimit(1)
                    Text("Seller").font(.caption).foregroundStyle(.secondary).layoutPriority(1)
                }
                if let words = VehicleMarketBlock.sellerWords(record: s.record, selling: s.selling) {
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
}

// MARK: The header's reader-driven auction form

/// The existing banner's form for an auction appearance the profile reader qualified (masthead.header_form):
/// the reported state, the auctioneer's mark or name once, the lot and run day. Day precision, no price.
struct VehicleAuctionFormStrip: View {
    let line: AuctionHeaderLine
    /// The line opens a list (several appearances): a chevron says so, since no auctioneer is named.
    var opensList = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(line.state).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    .lineLimit(1).minimumScaleFactor(0.8)
                    .accessibilityIdentifier("vehicle.auction.state")
                Spacer(minLength: 8)
                if let name = line.auctioneer {
                    Group {
                        if let logo = line.logo {
                            NukeSourceLogo(url: logo, name: name, height: 22, plainFallback: true)
                        } else {
                            Text(name).lineLimit(1).minimumScaleFactor(0.8)
                        }
                    }
                    .font(.caption.weight(.semibold))
                    .accessibilityIdentifier("vehicle.auction.auctioneer")
                } else if opensList {
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }
            }
            if let schedule = line.schedule {
                Text(schedule).font(.title3.weight(.bold)).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.7)
                    .accessibilityIdentifier("vehicle.auction.schedule")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// The door behind "N auction appearances on record": every equally ranked appearance, each row opening its own
/// inventory action. The list states that none is chosen.
struct VehicleAppearanceList: View {
    let rows: [AuctionAppearanceRow]
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(rows) { row in
                        Group {
                            if let route = row.inventory {
                                NavigationLink { ActorProfileView(route: route) } label: { label(row) }
                            } else if let url = row.source {
                                Link(destination: url) { label(row) }
                            } else {
                                label(row)
                            }
                        }
                        .accessibilityIdentifier("vehicle.auction.appearance.\(row.id)")
                    }
                } footer: {
                    Text("These appearances rank equally in the record. None is chosen as this car's auction, so no auctioneer, day or price is shown for it.")
                }
            }
            .navigationTitle("Auction appearances")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .accessibilityIdentifier("vehicle.auction.appearances")
    }

    private func label(_ row: AuctionAppearanceRow) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(row.title).font(.body.weight(.semibold)).monospacedDigit()
            if let detail = row.detail {
                Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
        }
    }
}

/// The auction form's items the banner does not say, as rows of the existing record table: the roster check
/// (opens the auctioneer's page, where its inventory is) and the unresolved hammer estimate (opens the market
/// comparison). No number is drawn for an estimate the reader has not established.
struct VehicleAuctionFormRows: View {
    let form: AuctionHeaderForm
    var onOpenAuctioneer: (() -> Void)?
    var onCompare: (() -> Void)?

    static func holdsRows(_ form: AuctionHeaderForm?, canCompare: Bool) -> Bool {
        guard let form, VehicleScreenRules.auctionHeaderLine(form) != nil else { return false }
        return VehicleScreenRules.auctionRosterRow(form) != nil
            || (canCompare && form.item("hammer_estimate")?.status == "not_established")
    }

    var body: some View {
        VStack(spacing: 0) {
            if let roster = VehicleScreenRules.auctionRosterRow(form) {
                RootedValueView(label: "Roster checked", value: roster.value, status: .attributed, decay: roster.sub,
                                onDrill: onOpenAuctioneer)
                    .accessibilityIdentifier("vehicle.auction.item.roster")
                Divider()
            }
            if form.item("hammer_estimate")?.status == "not_established", let onCompare {
                RootedValueView(label: "Hammer estimate", value: "Not established", status: .pending, onDrill: onCompare)
                    .accessibilityIdentifier("vehicle.auction.item.hammer_estimate")
                Divider()
            }
        }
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
