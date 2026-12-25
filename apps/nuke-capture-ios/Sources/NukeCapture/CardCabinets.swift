// CardCabinets.swift — the feed walks the shop cabinet by cabinet, top case first.
//
// Skylar, 2026-12-04: "a card shop doesnt display ultra rares in the same cabinets as commons". A card's cabinet is its
// earned dress (card_dress_tiers.cabinet, folded per car into vehicle_card_cohort by card_cohort_fold_run): 1 top case,
// 2 premium case, 3 foil case, 4 open shelf, 5 commons; 0 is a card with no cohort row yet. One read,
// `card_cabinets(p_hours)` (anon), gives each cabinet's label, how many live lots and asks it holds on the board now,
// and its live lots' vehicle ids. The feed shows one cabinet's cards (its live lots, and classified_ask_board with
// p_cabinet), and when a cabinet runs out it walks on to the next, so a commons card never sits between two top-case
// cards. The rail at the top jumps to any cabinet. When the read fails or returns nothing, the feed is every card, as
// before.

import SwiftUI

/// One row of card_cabinets.
struct CardCabinet: Decodable, Equatable, Identifiable, Sendable {
    let cabinet: Int
    let cabinet_label: String
    let tier_key: String?
    let live: Int
    let asks: Int
    let live_ids: [UUID]

    var id: Int { cabinet }
    var total: Int { live + asks }

    /// "9 live · 125 for sale"
    var countLine: String {
        [live > 0 ? "\(live.formatted()) live" : nil, asks > 0 ? "\(asks.formatted()) for sale" : nil]
            .compactMap { $0 }.joined(separator: " · ")
    }
}

enum CardCabinets {
    /// The walk: top case down to commons, then the cards not shelved yet.
    static let walk = [1, 2, 3, 4, 5, 0]

    static func read(hours: Int) async throws -> [CardCabinet] {
        struct Params: Encodable { let p_hours: Int }
        return try await withinBrowseBudget {
            try await SupabaseService.client.rpc("card_cabinets", params: Params(p_hours: hours)).execute().value
        }
    }

    /// The classified page waits for a cabinet. Use the same unfiltered feed as a failed read
    /// if this optional lookup stalls, and cancel the outstanding request when the timer wins.
    static func withinBrowseBudget(_ budget: Duration = .seconds(2),
                                   read: @escaping @Sendable () async throws -> [CardCabinet]) async throws -> [CardCabinet] {
        try await withThrowingTaskGroup(of: [CardCabinet].self) { group in
            defer { group.cancelAll() }
            group.addTask { try await read() }
            group.addTask {
                try await Task.sleep(for: budget)
                throw URLError(.timedOut)
            }
            guard let result = try await group.next() else { throw CancellationError() }
            return result
        }
    }

    /// The cabinet the walk goes to after `current`: the next one in `walk` that holds a card, or nil at the end.
    static func next(after current: Int, in cabinets: [CardCabinet]) -> Int? {
        guard let i = walk.firstIndex(of: current) else { return nil }
        return walk.dropFirst(i + 1).first { c in cabinets.first { $0.cabinet == c }.map { $0.total > 0 } ?? false }
    }

    /// Where the walk starts: the picked cabinet when it holds a card, else the first cabinet that does.
    static func start(picked: Int, in cabinets: [CardCabinet]) -> Int? {
        if cabinets.first(where: { $0.cabinet == picked })?.total ?? 0 > 0 { return picked }
        return walk.first { c in cabinets.first { $0.cabinet == c }.map { $0.total > 0 } ?? false }
    }

    /// The live lots of `cabinet`, in the order given: a lot in no cabinet's ids is not shelved yet (cabinet 0).
    static func live(_ items: [ExploreFeedItem], cabinet: Int, in cabinets: [CardCabinet]) -> [ExploreFeedItem] {
        let shelved = Dictionary(cabinets.flatMap { c in c.live_ids.map { ($0, c.cabinet) } }, uniquingKeysWith: { a, _ in a })
        return items.filter { item in (item.vehicleId.flatMap { shelved[$0] } ?? 0) == cabinet }
    }

    /// The cabinets with unshelved live lots counted in cabinet 0 when the read counted none there, so the walk
    /// reaches lots that joined after the cabinets were read.
    static func reaching(unshelved count: Int, in cabinets: [CardCabinet]) -> [CardCabinet] {
        guard count > 0, let i = cabinets.firstIndex(where: { $0.cabinet == 0 }), cabinets[i].total == 0 else { return cabinets }
        var all = cabinets
        let c = all[i]
        all[i] = CardCabinet(cabinet: c.cabinet, cabinet_label: c.cabinet_label, tier_key: c.tier_key,
                             live: count, asks: 0, live_ids: c.live_ids)
        return all
    }

    /// Whether the card at `index` opens its cabinet: the first card, or one whose cabinet differs from the card above.
    static func opens(_ index: Int, feed: [ExploreFeedItem], cabinetOf: [String: Int]) -> Int? {
        guard index < feed.count, let c = cabinetOf[feed[index].id] else { return nil }
        if index == 0 { return c }
        return cabinetOf[feed[index - 1].id] == c ? nil : c
    }
}

/// The cabinet's mark: its number in a square, the same mark the card's set line prints (CardSetMark).
struct CardCabinetMark: View {
    let cabinet: Int
    var size: CGFloat = 22

    var body: some View {
        Text(cabinet == 0 ? "–" : "\(cabinet)")
            .font(.system(size: size * 0.6, weight: .heavy, design: .rounded).monospacedDigit())
            .frame(width: size, height: size)
            .foregroundStyle(cabinet == 1 ? Color.black : Color.primary)
            .background {
                RoundedRectangle(cornerRadius: size * 0.22, style: .continuous)
                    .fill(cabinet == 1 ? AnyShapeStyle(Color.yellow.gradient) : AnyShapeStyle(Color.secondary.opacity(0.18)))
            }
            .accessibilityHidden(true)
    }
}

/// The rail at the top of the feed: every cabinet with a card, its count, the one being walked marked.
struct CardCabinetRail: View {
    let cabinets: [CardCabinet]
    let current: Int?
    let onPick: (Int) -> Void

    private var shown: [CardCabinet] {
        CardCabinets.walk.compactMap { c in cabinets.first { $0.cabinet == c && $0.total > 0 } }
    }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            GlassEffectContainer(spacing: NukeSpace.sm) {
                HStack(spacing: NukeSpace.sm) {
                    ForEach(shown) { c in
                        CardCabinetChip(cabinet: c, on: c.cabinet == current) { onPick(c.cabinet) }
                    }
                }
                .padding(.horizontal, NukeSpace.lg)
            }
        }
        .accessibilityIdentifier("cabinet-rail")
    }
}

/// One cabinet on the rail: its mark, name and count, in Apple's glass.
struct CardCabinetChip: View {
    let cabinet: CardCabinet
    let on: Bool
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.drill(depth: 1)
            action()
        } label: { label }
        .buttonStyle(.plain)
        .glassEffect(glass, in: .capsule)
        .accessibilityLabel(Text("\(cabinet.cabinet_label), \(cabinet.countLine)"))
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier("cabinet-\(cabinet.cabinet)")
    }

    private var glass: Glass {
        on ? Glass.regular.tint(Color.accentColor.opacity(0.25)).interactive() : Glass.regular.interactive()
    }

    private var label: some View {
        HStack(spacing: 6) {
            CardCabinetMark(cabinet: cabinet.cabinet, size: 20)
            VStack(alignment: .leading, spacing: 0) {
                Text(cabinet.cabinet_label).font(.caption.weight(.semibold)).lineLimit(1)
                Text(cabinet.total.formatted()).font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
            }
        }
        .padding(.leading, 6).padding(.trailing, 12).padding(.vertical, 6)
        .frame(minHeight: NukeSize.minTap)
        .contentShape(Capsule())
    }
}

/// The plate over the first card of a cabinet: its mark, its name and what it holds.
struct CardCabinetPlate: View {
    let cabinet: CardCabinet

    var body: some View {
        HStack(spacing: NukeSpace.sm) {
            CardCabinetMark(cabinet: cabinet.cabinet, size: 26)
            Text(cabinet.cabinet_label.uppercased())
                .font(.subheadline.weight(.heavy)).tracking(1.2)
            Rectangle().fill(Color.secondary.opacity(0.3)).frame(height: 1)
            Text(cabinet.countLine).font(.caption.monospacedDigit()).foregroundStyle(.secondary).lineLimit(1)
        }
        .padding(.horizontal, NukeSpace.lg)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("cabinet-plate-\(cabinet.cabinet)")
    }
}

extension View {
    /// Lays the cabinet's plate above this card when the card opens its cabinet.
    @ViewBuilder func cardCabinetPlate(_ cabinet: CardCabinet?) -> some View {
        if let cabinet {
            VStack(spacing: NukeSpace.md) {
                CardCabinetPlate(cabinet: cabinet)
                self
            }
        } else {
            self
        }
    }
}
