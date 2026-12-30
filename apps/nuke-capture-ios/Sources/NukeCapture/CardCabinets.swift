// CardCabinets.swift — the feed walks the shop cabinet by cabinet, top case first.
//
// Skylar, 2026-12-04: "a card shop doesnt display ultra rares in the same cabinets as commons". A card's cabinet is its
// earned dress (card_dress_tiers.cabinet, folded per car into vehicle_card_cohort by card_cohort_fold_run): 1 top case,
// 2 premium case, 3 foil case, 4 open shelf, 5 commons; 0 is a card with no cohort row yet. One read,
// `card_cabinets(p_hours)` (anon), gives each cabinet's label, how many live lots and asks it holds on the board now,
// and its live lots' vehicle ids. The feed shows one cabinet's cards (its live lots, and classified_ask_board with
// p_cabinet), and when a cabinet runs out it walks on to the next, so a commons card never sits between two top-case
// cards. The first heading jumps to any cabinet. When the read fails or returns nothing, the feed is every card, as
// before.

import SwiftUI

/// One row of card_cabinets.
struct CardCabinet: Codable, Equatable, Identifiable, Sendable {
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

/// The last answer of `card_cabinets`, in one file on the phone.
struct KeptCabinets: Sendable {
    static let shared = KeptCabinets(file: place)
    let file: URL
    private static var place: URL {
        #if DEBUG
        // A fixture launch starts without the cases another one kept.
        if FixtureBackend.isActive {
            return .temporaryDirectory.appending(path: "card-cabinets-\(ProcessInfo.processInfo.processIdentifier).json")
        }
        #endif
        return .cachesDirectory.appending(path: "card-cabinets.json")
    }
    /// Older than this the lots have mostly changed, and no cases is the truer answer.
    static let believed: TimeInterval = 24 * 3600

    func keep(_ rows: [CardCabinet]) {
        guard !rows.isEmpty, let data = try? JSONEncoder().encode(rows) else { return }
        try? data.write(to: file, options: .atomic)
    }

    func kept(now: Date = .now) -> [CardCabinet]? {
        guard let written = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
              now.timeIntervalSince(written) < Self.believed, let data = try? Data(contentsOf: file),
              let rows = try? JSONDecoder().decode([CardCabinet].self, from: data), !rows.isEmpty else { return nil }
        return rows
    }
}

enum CardCabinets {
    /// The walk: top case down to commons, then the cards not shelved yet.
    static let walk = [1, 2, 3, 4, 5, 0]

    /// The cases on the board now. When the server is slower than `budget`, or doesn't answer, the last cases this phone
    /// kept: a menu a few hours old beats none, and a lot that joined since is still reached, as not shelved yet.
    static func read(hours: Int, budget: Duration = .seconds(2)) async throws -> [CardCabinet] {
        try await read(budget: budget, shelf: .shared) {
            struct Params: Encodable { let p_hours: Int }
            return try await SupabaseService.client.rpc("card_cabinets", params: Params(p_hours: hours)).execute().value
        }
    }

    /// The request outlives its budget, so a slow answer is there for the next opening.
    static func read(budget: Duration, shelf: KeptCabinets, now: Date = .now,
                     fetch: @escaping @Sendable () async throws -> [CardCabinet]) async throws -> [CardCabinet] {
        let (answers, answer) = AsyncThrowingStream.makeStream(of: [CardCabinet].self)
        Task {
            do {
                let rows = try await fetch()
                shelf.keep(rows)
                answer.yield(rows)
                answer.finish()
            } catch { answer.finish(throwing: error) }
        }
        do {
            // A stream stops waiting when the budget runs out. Waiting on the task itself would not.
            return try await withinBrowseBudget(budget) {
                for try await rows in answers { return rows }
                throw CancellationError()
            }
        } catch {
            guard !Task.isCancelled, let kept = shelf.kept(now: now) else { throw error }
            return kept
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

/// One heading per case. The first is also the control for starting in
/// another case. The board counts precede personal filters and viewing history.
struct CardCabinetPlate: View {
    let cabinet: CardCabinet?
    let choices: [CardCabinet]
    let filtered: Bool
    let pick: (Int) -> Void
    @Environment(\.dynamicTypeSize) private var type

    private var available: [CardCabinet] {
        CardCabinets.walk.compactMap { c in choices.first { $0.cabinet == c && $0.total > 0 } }
    }

    var body: some View {
        let options = available
        if options.count > 1 || (cabinet == nil && !options.isEmpty) {
            Menu {
                Section(filtered ? "All cases before filters" : "Start with") {
                    ForEach(options) { item in
                        Button {
                            Haptics.drill(depth: 1)
                            pick(item.cabinet)
                        } label: {
                            if item.cabinet == cabinet?.cabinet {
                                Label(item.cabinet_label, systemImage: "checkmark")
                            } else { Text(item.cabinet_label) }
                            Text(item.countLine)
                        }
                        .accessibilityIdentifier("cabinet-\(item.cabinet)")
                    }
                }
            } label: {
                heading(changeable: true)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(cabinet.map { "Change case, \($0.cabinet_label)" } ?? "Browse cases")
            .accessibilityIdentifier(cabinet.map { "cabinet-plate-\($0.cabinet)" } ?? "cabinet-plate-any")
        } else {
            heading(changeable: false)
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier(cabinet.map { "cabinet-plate-\($0.cabinet)" } ?? "cabinet-plate-any")
        }
    }

    private func heading(changeable: Bool) -> some View {
        let layout = type >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
        return layout {
            HStack(spacing: NukeSpace.sm) {
                if let cabinet { CardCabinetMark(cabinet: cabinet.cabinet, size: 23) }
                else { Image(systemName: "rectangle.stack") }
                Text(cabinet?.cabinet_label ?? "Browse cases").font(.headline)
                if changeable { Image(systemName: "chevron.down").font(.caption.bold()).foregroundStyle(.secondary) }
            }
            if let cabinet, !filtered {
                if type < .xxLarge { Spacer(minLength: 0) }
                Text(cabinet.countLine).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, NukeSpace.lg)
        .frame(maxWidth: .infinity, minHeight: changeable ? NukeSize.minTap : 24, alignment: .leading)
        .contentShape(Rectangle())
    }
}
