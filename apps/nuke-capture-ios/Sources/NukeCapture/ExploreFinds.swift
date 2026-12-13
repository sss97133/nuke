import SwiftUI

/// A short-lived ordering hint for this viewer's Browse session. Use the same intentional
/// opens as ExploreSignals, synchronously at the door. Never train from the upload queue:
/// it loses acknowledged events and can contain other accounts and ownerless rows.
struct ExploreFinds {
    // Same one-response shortlist as web. No additional read per open.
    static let limit = 160
    static let lifetime: TimeInterval = 30 * 60
    private static let maximum = 2
    private static let stride = 6
    private struct Open {
        let id: String
        let kind: ExploreSignalEvent.Kind
        let key: String
        let make: String
        let year: Int?
        let at: Date
    }

    private var opens: [Open] = []
    private(set) var candidates: [ExploreFeedItem] = []
    private(set) var inserted: Set<String> = []
    private var deadlines: [String: Date] = [:]
    private var attempted: Set<String> = []
    // Keep at most two displaced ordinary cards, including their original contents.
    // Count only ordinary rows so staggered expiration cannot reverse neighbours.
    private var ordinary: [String: (card: ExploreFeedItem, offset: Int)] = [:]

    private func ordinaryOffset(before index: Int, in feed: [ExploreFeedItem]) -> Int {
        var offset = feed.prefix(index).filter { !inserted.contains($0.id) }.count
        for saved in ordinary.values.map(\.offset).sorted() where saved <= offset { offset += 1 }
        return offset
    }

    var nextCheck: Date? { deadlines.values.min() }

    static func canRead(_ tune: ExploreTuning, enabled: Bool) -> Bool {
        enabled && !tune.ebayPrivate && (!tune.hasPhases || tune.phases.contains(.classified))
    }

    /// Keep a little context across a refresh, never candidates or placements from the previous snapshot.
    mutating func beginLoad() {
        candidates = []
        inserted = []
        attempted = []
        ordinary = [:]
        deadlines = [:]
    }

    mutating func stopLearning() {
        candidates = []
        opens = []
        deadlines = [:]
    }

    mutating func receive(_ items: [ExploreFeedItem]) {
        candidates = Array(items.prefix(Self.limit))
    }

    mutating func opened(_ item: ExploreFeedItem, kind: ExploreSignalEvent.Kind,
                         choice: ExploreSignalEvent.Choice? = nil, now: Date) {
        guard kind == .openProfile || kind == .press || (kind == .choice && choice == .more),
              let key = ExplorePreferences.key(item),
              let make = ExplorePreferences.key(make: item.make, model: nil) else { return }
        opens.removeAll { $0.id == item.id && $0.kind == kind }
        opens.append(Open(id: item.id, kind: kind, key: key, make: make, year: item.year, at: now))
        opens = Array(opens.suffix(12))
    }

    /// Keep the entire visited prefix, even after scrolling back. Leave at least five
    /// ordinary cards between suggestions and add at most two per load, one per open.
    /// The server selects offers. Use the year of the model the viewer actually opened.
    /// Two Corvettes fifty years apart should not tie just because the name still fits.
    mutating func mix(into feed: inout [ExploreFeedItem], shown: Set<String>, tune: ExploreTuning,
                      prefs: ExplorePreferences, now: Date) {
        guard !tune.ebayPrivate, !candidates.isEmpty, !opens.isEmpty else { return }
        opens.removeAll { !(0..<Self.lifetime).contains(now.timeIntervalSince($0.at)) }
        let budget = min(Self.maximum, opens.count)
        guard attempted.count < budget,
              let through = feed.lastIndex(where: { shown.contains($0.id) }) else { return }
        let byVehicle = Dictionary(feed.compactMap { item in item.vehicleId.map { ($0, item.id) } },
                                   uniquingKeysWith: { first, _ in first })
        let excluded = attempted.union(feed[...through].map(\.id))
        let eligible = ExplorePreferences.apply(tune.apply(candidates), prefs).filter { item in
            guard !shown.contains(item.id), !excluded.contains(item.id), let vehicle = item.vehicleId,
                  byVehicle[vehicle] == nil || byVehicle[vehicle] == item.id,
                  let photo = CardArtGate.photoURL(item.image), photo.host != nil, photo.scheme == "https",
                  item.lowAsk(at: now) != nil else { return false }
            return true
        }
        func preferred(_ item: ExploreFeedItem) -> Bool {
            prefs.more.contains { ExplorePreferences.matchesMore(item, key: $0) }
        }
        typealias Rank = (preference: Int, recency: Int, era: Int, comparison: Int)
        let matches = eligible.compactMap { item -> (item: ExploreFeedItem, rank: Rank, interestUntil: Date)? in
            guard let key = ExplorePreferences.key(item) else { return nil }
            let chosen = preferred(item)
            // A '70 Charger open cannot by itself promote a '96 Dodge van.
            // Compare the years of this pair. Another open can match independently.
            func related(_ open: Open) -> Bool {
                guard key.hasPrefix(open.make) else { return false }
                guard !chosen, let year = item.year, let prior = open.year,
                      (1800...2200).contains(year), (1800...2200).contains(prior) else { return true }
                return abs(year - prior) <= 15
            }
            guard let recent = opens.lastIndex(where: related) else { return nil }
            let exact = opens.lastIndex { $0.key == key && related($0) }
            let group = chosen ? 2 : (exact != nil ? 1 : 0)
            let index = exact ?? recent
            let era: Int
            if let year = item.year, let opened = opens[index].year,
               (1800...2200).contains(year), (1800...2200).contains(opened) {
                let gap = abs(year - opened)
                era = gap <= 5 ? 2 : (gap <= 15 ? 1 : 0)
            } else {
                era = 0
            }
            // Prefer an outright low and a specific private declaration. Unknown stays neutral.
            // A disclosed issue remains attached to the card and its price details.
            let floor = item.position?.asked?.supportsAskRank == true && item.position?.asked?.at_or_below == 0 ? 2 : 0
            let seller = item.privateEbayAd ? 1 : (item.dealerEbayAd ? -1 : 0)
            let rank: Rank = (group, index, era, floor + seller)
            return (item, rank, opens[index].at.addingTimeInterval(Self.lifetime))
        }
        var slot = through + 1
        if let prior = feed.lastIndex(where: { inserted.contains($0.id) }) { slot = max(slot, prior + Self.stride) }
        var used = Set<UUID>()
        for match in matches.sorted(by: { $0.rank > $1.rank }) {
            guard attempted.count < budget, slot <= feed.count else { break }
            let item = match.item
            guard let vehicle = item.vehicleId, !used.contains(vehicle), !inserted.contains(item.id),
                  let until = item.lowAskUntil, let expires = item.askExpires else { continue }
            // Do not jump a run the person explicitly asked to see next.
            if !preferred(item) {
                while slot < feed.count, preferred(feed[slot]) { slot += 1 }
            }
            // Never replace a different or updated offer with the earlier snapshot.
            if let index = feed.firstIndex(where: { $0.id == item.id }) {
                guard index >= slot, feed[index].vehicleId == vehicle, feed[index].amount == item.amount,
                      feed[index].askWitnessed == item.askWitnessed, feed[index].lowAsk(at: now) != nil else { continue }
                let offset = ordinaryOffset(before: index, in: feed)
                ordinary[item.id] = (feed.remove(at: index), offset)
            }
            feed.insert(item, at: slot)
            used.insert(vehicle)
            inserted.insert(item.id)
            attempted.insert(item.id)
            deadlines[item.id] = min(until, expires, match.interestUntil)
            slot += Self.stride
        }
    }

    /// A later cabinet can return the same vehicle, even under a different event.
    mutating func excludingSuggestions(_ page: [ExploreFeedItem], feed: [ExploreFeedItem]) -> [ExploreFeedItem] {
        guard !inserted.isEmpty else { return page }
        let placed = feed.filter { inserted.contains($0.id) }
        var keep: [ExploreFeedItem] = []
        for card in page {
            if let match = placed.first(where: { $0.id == card.id || ($0.vehicleId != nil && $0.vehicleId == card.vehicleId) }) {
                // Pagination has consumed this ordinary slot, even if a suggestion occupies it now.
                if deadlines[match.id] != nil, ordinary[match.id] == nil {
                    let offset = ordinaryOffset(before: feed.count, in: feed) + keep.count
                    ordinary[match.id] = (card, offset)
                }
            } else {
                keep.append(card)
            }
        }
        return keep
    }

    /// Withhold expired offers ahead. Never shift a card underneath the viewer.
    mutating func expire(in feed: inout [ExploreFeedItem], shown: Set<String>, now: Date, enabled: Bool) {
        guard !deadlines.isEmpty else { return }
        let start = (feed.lastIndex { shown.contains($0.id) } ?? -1) + 1
        for (id, deadline) in deadlines {
            guard let i = feed.firstIndex(where: { $0.id == id }), i >= start else {
                deadlines[id] = nil
                ordinary[id] = nil
                continue
            }
            if !enabled || now >= deadline || feed[i].lowAsk(at: now) == nil {
                feed.remove(at: i)
                deadlines[id] = nil
                inserted.remove(id)
                guard let saved = ordinary.removeValue(forKey: id),
                      let until = saved.card.askExpires, until > now else { continue }
                let offset = saved.offset - ordinary.values.filter { $0.offset < saved.offset }.count
                let index = feed.indices.filter { !inserted.contains(feed[$0].id) }
                    .dropFirst(max(0, offset)).first ?? feed.count
                feed.insert(saved.card, at: max(start, index))
            }
        }
    }
}

/// A cross-cabinet card has no borrowed cabinet, grade or inventory count.
struct ExploreFindPlate: View {
    let item: ExploreFeedItem

    private var comparison: String {
        guard item.lowAsk(at: ServerClock.now()) != nil,
              let asked = item.position?.asked, let count = asked.at_or_below else {
            return "Compare this listing"
        }
        // A sole low is already printed on the card. Do not duplicate its rank.
        if count == 0 || !asked.supportsAskRank { return item.make.map { "More " + $0 } ?? "Low ask" }
        return "\(count) of \(asked.n) sampled asks this low or lower"
    }

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(comparison).font(.subheadline.weight(.semibold))
                if let report = item.offerDisclosure {
                    Text("Listing · \(report)").font(.subheadline).foregroundStyle(.primary)
                } else {
                    Text("Check title and condition.").font(.caption).foregroundStyle(.secondary)
                }
            }
        } icon: {
            Image(systemName: "rectangle.stack")
        }
        .accessibilityElement(children: .combine)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, NukeSpace.lg)
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("browse-suggestion")
    }
}

extension AskBoard {
    var browseCards: [ExploreFeedItem] {
        let stamp = ProfileClock.date(as_of)
        return rows.map { row in
            var card = ExploreFeedItem.from(row)
            card.asOf = stamp
            return card
        }
    }
}
