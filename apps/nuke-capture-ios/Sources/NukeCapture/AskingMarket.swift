// The aggregate in classified_ask_board always describes the entire time window.
// Matching rows have a separate, often later, clock and honor both selections.
import SwiftUI

struct AskingQuery: Hashable {
    var window: AskWindow = .d3
    var tier: AskTier?
    var source: String?
    var sort: AskSort = .newest

    var narrowed: Bool { source != nil || tier != nil }

    func accepts(_ response: AskBoard) -> Bool {
        guard response.pageReadable, response.window_hours == window.rawValue,
              ProfileClock.date(response.as_of) != nil else { return false }
        return response.rows.allSatisfy { row in
            !row.id.isEmpty && (source == nil || (row.sourceSlug ?? row.source) == source)
                && (tier == nil || row.tier == tier?.rawValue)
        }
    }

    func read(before: AskCursor? = nil, offset: Int = 0) async throws -> AskBoard {
        let board = try await AskBoard.fetch(hours: window.rawValue, tier: tier, sort: sort, limit: 60,
                                             offset: offset, source: source, before: before)
        guard accepts(board) else { throw URLError(.cannotParseResponse) }
        return board
    }
}

struct AskingPage {
    let query: AskingQuery
    let board: AskBoard
    private(set) var rows: [AskRow] = []
    private(set) var next: AskCursor?
    private(set) var offset = 0
    private var exhausted = false

    init(query: AskingQuery, board: AskBoard) {
        self.query = query
        self.board = board
        append(board)
    }

    var hasMore: Bool {
        if exhausted || offset > 100_000 { return false }
        if query.sort == .newest { return next != nil }
        return board.matching.map { offset < $0 } ?? false
    }

    mutating func append(_ page: AskBoard) {
        guard query.accepts(page) else { return }
        var seen = Set(rows.map(\.id))
        let new = page.rows.filter { seen.insert($0.id).inserted }
        rows.append(contentsOf: new)
        exhausted = new.isEmpty || (next != nil && next == page.next)
        next = query.sort == .newest ? page.next : nil
        offset += page.rows.count
    }
}

/// A missing bucket can mean zero only when all returned buckets reconcile.
/// Counts come from the full-window rollup, never from the first sixty listings.
struct AskingDistribution {
    struct Source: Identifiable {
        let id: String
        let count: Int
        var name: String { CapturedListings.sourceName(id) }
    }

    let tiers: [AskTier: Int]?
    let unpriced: Int?
    let sources: [Source]

    init(_ population: AskPopulation) {
        let total = population.listings
        func complete(_ counts: [String: Int]) -> Bool {
            guard population.hasTotal else { return false }
            var left = total
            for n in counts.values {
                guard n >= 0, n <= left else { return false }
                left -= n
            }
            return left == 0
        }

        if let counts = population.by_tier, complete(counts),
           counts.keys.allSatisfy({ $0 == "unpriced" || AskTier(rawValue: $0) != nil }),
           population.priced.map({ $0 == total - (counts["unpriced"] ?? 0) }) ?? true {
            tiers = Dictionary(uniqueKeysWithValues: AskTier.allCases.map { ($0, counts[$0.rawValue] ?? 0) })
            unpriced = counts["unpriced"] ?? 0
        } else {
            tiers = nil
            unpriced = nil
        }

        let counts = population.by_source
        if complete(counts), !counts.keys.contains("") {
            sources = counts.map { Source(id: $0.key, count: $0.value) }.sorted {
                $0.count == $1.count ? $0.id < $1.id : $0.count > $1.count
            }
        } else { sources = [] }
    }
}

struct AskingMarket: View {
    let board: AskBoard
    @Binding var query: AskingQuery
    @State private var details = false
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        let distribution = AskingDistribution(board.population)
        VStack(alignment: .leading, spacing: 9) {
            let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
            layout {
                VStack(alignment: .leading, spacing: 2) {
                    if board.population.hasTotal {
                        Text(board.population.listings.formatted()).font(.title.bold()).monospacedDigit()
                        Text("Listings seen · " + query.window.label).font(.caption).foregroundStyle(.secondary)
                    } else {
                        Text("Total unavailable").font(.subheadline)
                    }
                }
                if !type.isAccessibilitySize { Spacer(minLength: 4) }
                Button { details = true } label: {
                    HStack(spacing: 5) {
                        if let raw = board.populationAsOf, let date = ProfileClock.date(raw) {
                            Text(date.formatted(date: .abbreviated, time: .shortened))
                        } else { Text("Coverage") }
                        Image(systemName: "info.circle")
                    }
                    .font(.caption).frame(minHeight: 44)
                }
                .buttonStyle(.plain).foregroundStyle(.secondary)
                .accessibilityIdentifier("asks.coverage")
            }
            if let counts = distribution.tiers {
                priceChart(counts)
                if let missing = distribution.unpriced, missing > 0 {
                    Text("\(missing.formatted()) without a price").font(.caption).foregroundStyle(.secondary)
                }
            } else {
                Text("Price distribution unavailable").font(.caption).foregroundStyle(.secondary)
            }
            if !distribution.sources.isEmpty {
                sourceButtons(distribution.sources)
            }
        }
        .sheet(isPresented: $details) { coverage(distribution) }
    }

    @ViewBuilder private func priceChart(_ counts: [AskTier: Int]) -> some View {
        let top = max(1, counts.values.max() ?? 1)
        if type.isAccessibilitySize {
            ForEach(AskTier.allCases) { tier in
                tierButton(tier, count: counts[tier] ?? 0, peak: top, large: true)
            }
        } else {
            HStack(alignment: .bottom, spacing: 6) {
                ForEach(AskTier.allCases) { tier in
                    tierButton(tier, count: counts[tier] ?? 0, peak: top, large: false)
                }
            }
        }
    }

    private func tierButton(_ tier: AskTier, count: Int, peak: Int, large: Bool) -> some View {
        let selected = query.tier == tier
        let ink = query.tier == nil || selected ? Color.accentColor : Color(uiColor: .systemGray4)
        return Button {
            query.tier = selected ? nil : tier
        } label: {
            if large {
                VStack(alignment: .leading, spacing: 4) {
                    Text(tier.label).font(.body.weight(.medium))
                    Text(count.formatted()).font(.headline)
                    GeometryReader { geo in
                        Rectangle().fill(ink).frame(width: geo.size.width * CGFloat(count) / CGFloat(peak))
                    }.frame(height: 8)
                }.frame(maxWidth: .infinity, alignment: .leading)
            } else {
                VStack(spacing: 5) {
                    Text(count.formatted()).font(.caption.weight(.medium)).monospacedDigit()
                    Rectangle()
                        .fill(ink)
                        .frame(height: 57 * CGFloat(count) / CGFloat(peak))
                    Text(tier.label).font(.caption2.weight(.medium))
                }
                .lineLimit(1).minimumScaleFactor(0.65)
                .frame(maxWidth: .infinity, minHeight: 102, alignment: .bottom)
                .contentShape(Rectangle())
            }
        }
        .foregroundStyle(selected ? Color.accentColor : Color.primary)
        .buttonStyle(.plain)
        .accessibilityLabel("Asking \(tier.label)")
        .accessibilityValue("\(count.formatted()) listings")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("asks.tier." + tier.rawValue)
    }

    private func sourceButtons(_ sources: [AskingDistribution.Source]) -> some View {
        let columns = type.isAccessibilitySize ? 1 : min(4, sources.count)
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: columns)) {
            ForEach(sources) { source in
                let selected = query.source == source.id
                Button {
                    query.source = selected ? nil : source.id
                } label: {
                    VStack(spacing: 3) {
                        if !type.isAccessibilitySize, let url = VehicleFirstScreen.sourceMarkURL(label: source.name) {
                            let ratio = NukeSourceLogo.bundledMark(url: url, name: source.name)
                                .map { $0.size.width / max($0.size.height, 1) } ?? 3
                            NukeSourceLogo(url: url, name: source.name, height: min(23, 58 / max(1, ratio)), plainFallback: true)
                                .frame(height: 29)
                        } else {
                            Text(source.name).font(.caption.weight(.semibold))
                                .lineLimit(type.isAccessibilitySize ? nil : 2).minimumScaleFactor(0.75)
                                .frame(minHeight: 29)
                        }
                        Text(source.count.formatted()).font(.caption.weight(.medium)).monospacedDigit()
                        Rectangle().fill(selected ? Color.accentColor : .clear).frame(height: 2)
                    }
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(selected ? Color.accentColor : Color.primary)
                .accessibilityLabel(source.name)
                .accessibilityValue("\(source.count.formatted()) listings")
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier("asks.source." + source.id)
            }
        }
    }

    private func coverage(_ distribution: AskingDistribution) -> some View {
        NavigationStack {
            List {
                Section {
                    reading("Counts", board.populationAsOf)
                    reading("Newest sighting", board.newest_seen_at ?? board.population.newest_seen_at)
                    reading("Page read", board.as_of)
                } footer: {
                    Text("Counts cover all listings seen in this period. Selecting a source or price range narrows the rows below. A listing may have been posted earlier or since withdrawn.")
                }
                Section("Price comparison") {
                    let p = board.population
                    if let n = p.priced { LabeledContent("With a price", value: n.formatted()) }
                    if let n = distribution.unpriced { LabeledContent("Without a price", value: n.formatted()) }
                    if let n = p.positioned_sold { LabeledContent("Compared with sales", value: n.formatted()) }
                    if let n = p.positioned_asked { LabeledContent("Compared with other asks", value: n.formatted()) }
                    if let n = p.in_band { LabeledContent("In Nuke’s band", value: n.formatted()) }
                    if let pp = board.price_population {
                        LabeledContent("Recorded sales", value: pp.sales.formatted())
                        LabeledContent("Model families", value: pp.families.formatted())
                        reading("Comparison updated", pp.refreshed_at)
                    }
                    Text("The seller sets the asking price. A car can appear in both comparison groups.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Section("Sources") {
                    ForEach(distribution.sources) { source in LabeledContent(source.name, value: source.count.formatted()) }
                }
            }
            .navigationTitle("Listings seen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { details = false } } }
        }
    }

    private func reading(_ title: String, _ raw: String?) -> some View {
        let date = raw.flatMap { ProfileClock.date($0) }
        return LabeledContent(title, value: date?.formatted(date: .abbreviated, time: .standard) ?? "Unavailable")
    }
}
