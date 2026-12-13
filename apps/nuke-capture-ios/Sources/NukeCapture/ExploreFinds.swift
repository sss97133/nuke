import SwiftUI

/// A short-lived ordering hint for this viewer's Browse session. Use the same intentional
/// opens as ExploreSignals, synchronously at the door. Never train from the upload queue:
/// it loses acknowledged events and can contain other accounts and ownerless rows.
struct ExploreFinds {
    static let limit = 60
    static let lifetime: TimeInterval = 30 * 60
    private static let maximum = 2
    private static let stride = 6
    private struct Open {
        let id: String
        let kind: ExploreSignalEvent.Kind
        let key: String
        let make: String
        let at: Date
    }

    private var opens: [Open] = []
    private(set) var candidates: [ExploreFeedItem] = []
    private(set) var inserted: Set<String> = []
    private var deadlines: [String: Date] = [:]
    var nextCheck: Date? { deadlines.values.min() }

    static func canRead(_ tune: ExploreTuning, enabled: Bool) -> Bool {
        enabled && !tune.ebayPrivate && (!tune.hasPhases || tune.phases.contains(.classified))
    }

    /// Keep a little context across a refresh, never candidates or placements from the previous snapshot.
    mutating func beginLoad() {
        candidates = []
        inserted = []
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
        opens.append(Open(id: item.id, kind: kind, key: key, make: make, at: now))
        opens = Array(opens.suffix(12))
    }

    /// Keep the entire visited prefix, even after scrolling back. Leave at least five
    /// ordinary cards between suggestions and add at most two per load, one per open.
    /// The server selects offers. Here we recheck expiry and order by explicit preference,
    /// exact model, then same make. More recent opens break ties, then the reader's order.
    mutating func mix(into feed: inout [ExploreFeedItem], shown: Set<String>, tune: ExploreTuning,
                      prefs: ExplorePreferences, now: Date) {
        guard !tune.ebayPrivate, !candidates.isEmpty, !opens.isEmpty else { return }
        opens.removeAll { !(0..<Self.lifetime).contains(now.timeIntervalSince($0.at)) }
        let budget = min(Self.maximum, opens.count)
        guard inserted.count < budget,
              let through = feed.lastIndex(where: { shown.contains($0.id) }) else { return }
        let byVehicle = Dictionary(feed.compactMap { item in item.vehicleId.map { ($0, item.id) } },
                                   uniquingKeysWith: { first, _ in first })
        let excluded = inserted.union(feed[...through].map(\.id))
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
        let matches = eligible.compactMap { item -> (item: ExploreFeedItem, rank: Int, interestUntil: Date)? in
            guard let key = ExplorePreferences.key(item),
                  let recent = opens.lastIndex(where: { key.hasPrefix($0.make) }) else { return nil }
            let exact = opens.lastIndex { $0.key == key }
            let group = preferred(item) ? 2 : (exact != nil ? 1 : 0)
            let index = exact ?? recent
            return (item, group * opens.count + index, opens[index].at.addingTimeInterval(Self.lifetime))
        }
        var slot = through + 1
        if let prior = feed.lastIndex(where: { inserted.contains($0.id) }) { slot = max(slot, prior + Self.stride) }
        var used = Set<UUID>()
        for match in matches.sorted(by: { $0.rank > $1.rank }) {
            guard inserted.count < budget, slot <= feed.count else { break }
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
                feed.remove(at: index)
            }
            feed.insert(item, at: slot)
            used.insert(vehicle)
            inserted.insert(item.id)
            deadlines[item.id] = min(until, expires, match.interestUntil)
            slot += Self.stride
        }
    }

    /// A later cabinet can return the same vehicle, even under a different event.
    func excludingSuggestions(_ page: [ExploreFeedItem], feed: [ExploreFeedItem]) -> [ExploreFeedItem] {
        guard !inserted.isEmpty else { return page }
        let vehicles = Set(feed.filter { inserted.contains($0.id) }.compactMap(\.vehicleId))
        return page.filter { item in
            !inserted.contains(item.id) && !(item.vehicleId.map(vehicles.contains) ?? false)
        }
    }

    /// Withhold expired offers ahead. Never shift a card underneath the viewer.
    mutating func expire(in feed: inout [ExploreFeedItem], shown: Set<String>, now: Date, enabled: Bool) {
        guard !deadlines.isEmpty else { return }
        let start = (feed.lastIndex { shown.contains($0.id) } ?? -1) + 1
        for (id, deadline) in deadlines {
            guard let i = feed.firstIndex(where: { $0.id == id }), i >= start else {
                deadlines[id] = nil
                continue
            }
            if !enabled || now >= deadline || feed[i].lowAsk(at: now) == nil {
                feed.remove(at: i)
                deadlines[id] = nil
            }
        }
    }
}

/// A cross-cabinet card has no borrowed cabinet, grade or inventory count.
struct ExploreFindPlate: View {
    let make: String?

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(make.map { "More " + $0 } ?? "Low ask").font(.subheadline.weight(.semibold))
                Text("Low ask · Check title and condition.").font(.caption).foregroundStyle(.secondary)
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
