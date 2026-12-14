import Foundation

/// A display choice for an open lot, never a vehicle grade. The server
/// already assigns the cabinet, a comparison with other open lots and
/// independently sourced production tiers. A high price alone is insufficient.
struct CardShowcase: Equatable {
    let lot: String
    let vehicle: UUID
    let snapshot: Date
    let read: Date
    let bidders: Int
    let watchers: Int
    let cabinet: String
    let production: String?

    private static let freshness: TimeInterval = 48 * 3600

    static func select(item: ExploreFeedItem, face: CardFace?, foil: CardFoilRecipe?,
                       cohort: CardCohort?, room: CardLotEngagement?, now: Date) -> Self? {
        guard item.kind == .live, !item.liveStatusUnavailable, let id = item.vehicleId,
              item.lotId.flatMap(UUID.init(uuidString:)) == id,
              let url = item.link, url.scheme == "https", url.host != nil,
              let end = item.endsAt, end > now,
              let entered = item.ingestedAt, entered <= now,
              let face, face.vehicleId == id, face.frameKey == "tech",
              let cohort, cohort.vehicleId == id,
              let stamp = ProfileClock.date(cohort.asOf), stamp >= entered,
              (0...freshness).contains(now.timeIntervalSince(stamp)),
              cohort.points?["identity"]?.key == "resolved",
              cohort.points?["engagement"]?.key == "top_quartile",
              cohort.points?["condition"]?.key != "witnessed_bottom",
              let room, room.vehicleId == id, let watchers = room.watchers, watchers > 0,
              room.pageBasis?.hasPrefix("the live listing's page") == true,
              let read = ProfileClock.date(room.threadReadAt), let page = ProfileClock.date(room.pageReadAt),
              min(read, page) >= entered, max(read, page) <= now,
              now.timeIntervalSince(min(read, page)) <= freshness,
              let bidders = room.bidders, bidders >= 2, let bids = room.bids, bids >= bidders,
              let comments = room.comments, comments > 0 else { return nil }

        let print = TradingCardPrint(item: item, face: face, foil: foil, rail: nil)
        switch (cohort.cabinet, cohort.dressTier) {
        case (1, "grail"): break
        case (2, "premium"):
            guard let tier = print.productionTier, [.rare, .ultra, .grail, .oneOff].contains(tier) else { return nil }
        default: return nil
        }
        return Self(lot: item.id, vehicle: id, snapshot: stamp, read: min(read, page),
                    bidders: bidders, watchers: watchers, cabinet: cohort.cabinetLabel, production: print.builtLine)
    }

    var explanation: String {
        let when = min(snapshot, read).formatted(date: .abbreviated, time: .shortened)
        return "\(cabinet) · \(bidders.formatted()) bidders · \(watchers.formatted()) watching. Watchers ranked in the top quarter of the price group. Oldest reading \(when)."
    }
}

extension ExploreFeedItem {
    var offerDisclosure: String? {
        guard kind == .classified else { return nil }
        var details = [String]()
        if let status = offerTitleStatus, !CardFace.isPlaceholder(status) {
            details.append(status == "missing" ? "no title" : "\(status) title")
        }
        if let value = NukeDisplay.text(condition), !CardFace.isPlaceholder(value) {
            // Some forms report a clean title and salvage condition together.
            // Keep each field's meaning, including the ad's verbatim warning.
            let parts = value.components(separatedBy: " · ")
            if parts.first?.lowercased() == "salvage" {
                details.append("salvage condition")
                details.append(contentsOf: parts.dropFirst())
            } else {
                details.append(value)
            }
        }
        return details.isEmpty ? nil : details.joined(separator: " · ")
    }

    var drivetrainAbsent: Bool {
        kind == .classified && NukeDisplay.text(condition)?.lowercased() == "no engine or transmission"
    }

    /// An offer can be worth investigating without earning an acrylic
    /// holder. Only compare known, unexpired asks to two independently
    /// labelled distributions for exactly that family and model year.
    /// A low-ask marker carries no absolute rank. The source totals can
    /// describe a different population from the reported rank.
    func showsLowAsk(at now: Date) -> Bool {
        position?.asked?.at_or_below == 0 && lowAsk(at: now) != nil
    }

    func lowAsk(at now: Date) -> String? {
        // The shared classified board admits this offer. Local rendering
        // can withhold an expired or incomplete comparison, never grant it.
        guard let lowAskUntil, lowAskUntil > now,
              kind == .classified, !liveStatusUnavailable, let year, vehicleId != nil,
              let link, link.scheme == "https", link.host != nil,
              priceKind == nil || priceKind == "asking" || priceKind == "buy_it_now",
              let price = amount, price.isFinite, price > 0,
              // Withhold the comparison badge on conventional placeholder amounts.
              ![1, 123, 1234, 12345, 123456].contains(price),
              let witnessed = askWitnessed, (0...72 * 3600.0).contains(now.timeIntervalSince(witnessed)),
              let until = askExpires, now < until,
              let position, position.basis == "asked", let key = position.family_id,
              UUID(uuidString: key) != nil, !position.family.isEmpty,
              let asks = position.asked, let sales = position.sold,
              asks.n >= 10, sales.n >= ExploreAnalytics.minSales,
              let atOrBelow = asks.at_or_below, atOrBelow >= 0, atOrBelow <= asks.n / 10 else { return nil }

        for sample in [asks, sales] {
            guard sample.thin == false, sample.year_from == year, sample.year_to == year,
                  let stamp = ProfileClock.date(sample.as_of),
                  (0...7 * 86400.0).contains(now.timeIntervalSince(stamp)),
                  let low = sample.p25, let median = sample.p50, let high = sample.p75,
                  high.isFinite, price < low, low <= median, median <= high else { return nil }
        }
        let note = offerTitleStatus == "missing"
            ? "Ad reports no title. Check ownership papers and frame condition."
            : "Check the title, rust and running condition with the seller."
        let rank = asks.supportsAskRank ? "\(atOrBelow) of \(asks.n) sampled asks at or below this price. " : ""
        return "\(rank)Below the lower quartile of \(sales.n) recorded sales. \(note)"
    }
}
