// ExploreDiscoveryPreviews.swift — #Previews for the discovery card's price chip and its price sheet, from real
// records (read-only, Nov 30, 2026, times AST). Values are fixtures copied from the database; nothing here reads
// or writes it. Photos are left out so previews render offline; a gradient stands in for the photo.
//
//   1970 Ford F-250 Custom Explorer — BaT live, bid $5,800, 18h left, no reserve, Burlington WA. The band is
//     this pass's read-only computation (1.69× median last-18h climb over 252 sold 1967–72 F-250s), not a
//     live_finish_estimates row.
//   1977 Honda XL75 — BaT live, bid $1,600. Its 11-sale cohort mixes XL70–XL100, so it is shown as thin (rough).
//   1972 Chevrolet C20 Pickup — BaT live, bid $9,000, 1d 18h left; no fresh projection, so no range.
//   2004 Mercedes-Benz SL500 — sold $29,750 on BaT; 135 sold, p25 $14,225, p75 $20,216.50. The feed has no
//     sold phase yet; this fixture shows the cohort placement only.
//   1977 Chevrolet Blazer K5 — owner-held, reported $189,000, LS3 swap: stock prices don't apply (no range).
//   1972 Chevrolet 3500 — Craigslist ask $3,000. Its only cohort is other asks, which the gate refuses.
//     Listing text calls it a 2WD flatbed. The card weighs that configuration, not just the ask, and shows
//     Skylar's expert note ("Worth more as parts"; titled frame + solid cab ≈ $500) labelled as a user note.

#if DEBUG
import SwiftUI

enum ExploreDiscoveryFixtures {
    static func item(_ id: String, kind: ExploreFeedItem.Kind, title: String, amount: Double, label: String,
                     source: String, hoursLeft: Double? = nil, year: Int, make: String, model: String,
                     location: String?, facts: String? = nil) -> ExploreFeedItem {
        ExploreFeedItem(id: id, kind: kind, title: title, image: nil, amount: amount, amountLabel: label,
                        endsAt: hoursLeft.map { Date().addingTimeInterval($0 * 3600) }, source: source,
                        location: location, facts: facts, seen: nil, vehicleId: nil,
                        year: year, make: make, model: model, link: nil)
    }

    static let f250 = item("live:4ae0b3f5", kind: .live, title: "1970 Ford F-250 Custom Explorer", amount: 5_800,
                           label: "Current bid", source: "Bring a Trailer", hoursLeft: 18.2, year: 1970, make: "Ford",
                           model: "F-250", location: "Burlington, WA", facts: "No reserve")
    static let f250Rail = ExplorePriceRail.build(basis: .projected, caption: ExplorePriceRail.projectedCaption,
                                                 low: 7_492, high: 11_792, at: 5_800)

    static let xl75 = item("live:10b7be62", kind: .live, title: "1977 Honda XL75", amount: 1_600, label: "Current bid",
                           source: "Bring a Trailer", hoursLeft: 15.7, year: 1977, make: "Honda", model: "XL75",
                           location: "Campbell, CA", facts: "No reserve")
    static let xl75Rail: ExplorePriceRail = {
        var r = ExplorePriceRail.plain(caption: ExplorePriceRail.noOpinion)
        let g = ExplorePriceRail.build(basis: .cohort, caption: "", low: 2_100, high: 4_250, at: 1_600)
        r.rough = .init(n: 11, low: 2_100, high: 4_250, bandStart: g.bandStart, bandEnd: g.bandEnd, marker: g.marker)
        return r
    }()

    static let c20 = item("live:e0aba2c1", kind: .live, title: "1972 Chevrolet C20 Pickup", amount: 9_000,
                          label: "Current bid", source: "Bring a Trailer", hoursLeft: 42, year: 1972, make: "Chevrolet",
                          model: "C20", location: "Roseburg, OR")
    static let c20Rail = ExplorePriceRail.plain(caption: nil)

    static let sl500 = item("ask:d0103418", kind: .classified, title: "2004 Mercedes-Benz SL500", amount: 29_750,
                            label: "Sold", source: "Bring a Trailer", year: 2004, make: "Mercedes-Benz", model: "SL500",
                            location: "Woodland Hills, CA")
    static let sl500Rail: ExplorePriceRail = {
        var r = ExplorePriceRail.build(basis: .cohort, caption: ExplorePriceRail.cohortCaption,
                                       low: 14_225, high: 20_216.5, at: 29_750)
        r.looseMatch = true
        return r
    }()

    static let k5 = item("ask:e08bf694", kind: .classified, title: "1977 Chevrolet Blazer K5", amount: 189_000,
                         label: "Reported sold", source: "Nuke", year: 1977, make: "Chevrolet", model: "Blazer K5",
                         location: "Boulder City, NV")
    static let k5Rail = ExplorePriceRail.plain(caption: "Stock prices don't apply")

    static let c3500: ExploreFeedItem = {
        var row = item("ask:f8d29aeb", kind: .classified, title: "1972 Chevrolet 3500", amount: 3_000,
                       label: "Asking", source: "Craigslist", year: 1972, make: "Chevrolet", model: "3500",
                       location: "Cotati, CA")
        // Listing title tokens the structured headline drops; not invented configuration.
        row.listingTitle = "1972 Chevy 3500 2wd flatbed"
        return row
    }()
    static let c3500Rail = ExplorePriceRail.plain(caption: ExplorePriceRail.noOpinion)

    static let all: [(ExploreFeedItem, ExplorePriceRail)] = [
        (f250, f250Rail), (xl75, xl75Rail), (c20, c20Rail), (sl500, sl500Rail), (k5, k5Rail), (c3500, c3500Rail),
    ]
}

private struct FixtureChip: View {
    let item: ExploreFeedItem
    let rail: ExplorePriceRail
    var body: some View {
        ZStack(alignment: .bottomLeading) {
            LinearGradient(colors: [.gray.opacity(0.5), .black.opacity(0.85)], startPoint: .top, endPoint: .bottom)
            ExploreCardOverlay(item: item, rail: rail, onWhy: {})
                .padding(NukeSpace.lg)
        }
        .aspectRatio(NukeSize.heroPhotoAspect, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: NukeRadius.hero, style: .continuous))
    }
}

#Preview("Discovery price chips") {
    ScrollView {
        VStack(spacing: NukeSpace.lg) {
            ForEach(ExploreDiscoveryFixtures.all.indices, id: \.self) { i in
                let pair = ExploreDiscoveryFixtures.all[i]
                VStack(alignment: .leading, spacing: 4) {
                    Text(pair.0.title).font(.nukeCardTitle)
                    if let phrase = ExploreCardCopy.phrase(item: pair.0, rail: pair.1) {
                        Text(phrase).font(.caption).foregroundStyle(.secondary)
                    }
                    FixtureChip(item: pair.0, rail: pair.1)
                }
            }
        }
        .padding()
    }
}

#Preview("Price sheet chart: F-250") {
    List { Section { ExploreRelationChart(item: ExploreDiscoveryFixtures.f250, rail: ExploreDiscoveryFixtures.f250Rail) } }
}

#Preview("Price sheet chart: SL500") {
    List { Section { ExploreRelationChart(item: ExploreDiscoveryFixtures.sl500, rail: ExploreDiscoveryFixtures.sl500Rail) } }
}

#Preview("Price sheet chart: XL75 (thin)") {
    List { Section { ExploreRelationChart(item: ExploreDiscoveryFixtures.xl75, rail: ExploreDiscoveryFixtures.xl75Rail) } }
}

#Preview("Price sheet: 3500 parts note") {
    List {
        ExploreConfigSection(item: ExploreDiscoveryFixtures.c3500)
        if let note = ExploreUserNote.matching(ExploreDiscoveryFixtures.c3500) {
            ExploreUserNoteSection(note: note)
        }
    }
}

/// The one vehicle card at each size, from the same real fixtures (photos left out so it renders offline).
#Preview("NukeVehicleCard sizes") {
    let live = ExploreDiscoveryFixtures.f250
    let ask = ExploreDiscoveryFixtures.c3500
    ScrollView {
        VStack(alignment: .leading, spacing: NukeSpace.xl) {
            NukeVehicleCard(size: .feed, name: live.title, year: live.year, make: live.make, detail: live.location,
                            price: NukeCardPrice("Bid", live.amount))
                .padding(.horizontal, NukeSpace.lg)
            NukeVehicleCard(size: .board, name: ask.title, detail: NukeDisplay.joined([ask.source, ask.location]),
                            price: NukeCardPrice("Asking", ask.amount)) {
                if let facts = ask.facts { Text(facts).font(.caption).foregroundStyle(.secondary) }
            }
            LazyVGrid(columns: [GridItem(.flexible(), spacing: NukeSpace.md), GridItem(.flexible())], spacing: NukeSpace.lg) {
                NukeVehicleCard(size: .tile, name: live.title, detail: live.location,
                                badge: NukeCardBadge(text: "LIVE", tint: .blue))
                NukeVehicleCard(size: .tile, name: ask.title, detail: ask.location)
            }
            .padding(.horizontal, NukeSpace.lg)
            NukeVehicleCard(size: .row, name: ask.title, detail: ask.location, showsChevron: true)
                .padding(.horizontal, NukeSpace.lg)
        }
    }
}
#endif
