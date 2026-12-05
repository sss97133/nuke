#if DEBUG
import SwiftUI

/// Screenshot loop for the printed card: NUKE_DEBUG_SCREEN=cards hosts one live lot's trading card at feed width, in
/// the frame NUKE_DEBUG_CARD_FRAME pins (house by default), with its face, foil and rail read as the feed reads them.
/// NUKE_DEBUG_CARD_INDEX picks the lot (open lots with a photo, newest board order); NUKE_DEBUG_CARD_ZONEMAP=1 lays
/// the zone map (card_frame_layers) over it. Real rows only; nothing is fabricated.
struct DebugCardHost: View {
    @State private var item: ExploreFeedItem?
    @State private var face: CardFace?
    @State private var foil: CardFoilRecipe?
    @State private var failed = false

    private var env: [String: String] { ProcessInfo.processInfo.environment }

    var body: some View {
        if let key = env["NUKE_DEBUG_CARD_FIXTURE"] { fixtureSheet(key) } else { liveCard }
    }

    /// NUKE_DEBUG_CARD_FIXTURE=<TradingCardFixtures key>: that fixture car printed in every frame (or the one
    /// NUKE_DEBUG_CARD_FRAME pins) at NUKE_DEBUG_CARD_WIDTH points, 189 (a two-across browse cell) by default. No
    /// network read picks the car, so CardDensityUITests can measure every frame at a size no phone screen pins.
    private func fixtureSheet(_ key: String) -> some View {
        let car = TradingCardFixtures.car(key)
        // NUKE_DEBUG_CARD_CASE prints the same car as another feed row (TradingCardFixtures.print(_:as:)):
        // no_reserve, unknown, last_hour or ask.
        let print = TradingCardFixtures.print(car, as: env["NUKE_DEBUG_CARD_CASE"] ?? "")
        let width = CGFloat(Double(env["NUKE_DEBUG_CARD_WIDTH"] ?? "") ?? 189)
        let frames = TradingCardFrame(rawValue: env["NUKE_DEBUG_CARD_FRAME"] ?? "").map { [$0] } ?? TradingCardFrame.allCases
        return GeometryReader { g in
            let across = max(1, Int((g.size.width - 8) / (width + 8)))
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(stride(from: 0, to: frames.count, by: across)), id: \.self) { at in
                        HStack(alignment: .top, spacing: 8) {
                            ForEach(frames[at..<min(at + across, frames.count)]) { frame in
                                TradingCard(frame: frame, print: print) {
                                    NukePhoto(url: car.photo, maxPixel: 600).cardFoil(print.foil, sheet: 0)
                                }
                                .frame(width: width)
                                // The card's own outline for a UI test: the card element's frame also spans its photo,
                                // which is drawn wider than the card and clipped.
                                .background(Color.clear.accessibilityElement()
                                    .accessibilityIdentifier("card-box-\(frame.rawValue)"))
                            }
                        }
                    }
                }
                .padding(8)
            }
        }
    }

    private var liveCard: some View {
        ScrollView {
            if let item {
                let frame = TradingCardFrame(rawValue: env["NUKE_DEBUG_CARD_FRAME"] ?? "") ?? .house
                let print = TradingCardPrint(item: item, face: face, foil: foil,
                                             rail: ExplorePriceRail.make(item: item, estimate: nil, fresh: false),
                                             copyID: FixtureBackend.isActive ? CardImprintFixtures.requestedCopy : nil)
                TradingCard(frame: frame, print: print) {
                    NukePhoto(url: NukeImage.thumb(item.image, width: 1080), maxPixel: 1280)
                        .cardFoil(foil, live: item.kind == .live ? CardFoilLive.strength(endsAt: item.endsAt) : nil, sheet: 0)
                }
                .overlay { if env["NUKE_DEBUG_CARD_ZONEMAP"] == "1" { CardZoneMapOverlay(frame: frame) } }
                .frame(maxWidth: FixtureBackend.isActive && env["NUKE_FIXTURE_CARD_WIDTH"] == "compact" ? 185 : .infinity)
                .padding(.horizontal, 12)
                .padding(.top, 8)
            } else if failed {
                Text("No open lot to draw.").foregroundStyle(.secondary)
            } else {
                ProgressView()
            }
        }
        .task { await load() }
    }

    private func load() async {
        if FixtureBackend.isActive && CardImprintFixtures.enabled {
            let sample = CardImprintFixtures.sample.print
            (item, face, foil) = (sample.item, sample.face, sample.foil)
            return
        }
        guard let board = try? await LiveBoard.fetch(maxAge: 30) else { failed = true; return }
        let lots = board.open(at: Date()).map(ExploreFeedItem.from).filter { $0.image != nil }
        let i = Int(env["NUKE_DEBUG_CARD_INDEX"] ?? "") ?? 0
        guard !lots.isEmpty else { failed = true; return }
        let pick = lots[min(max(i, 0), lots.count - 1)]
        async let f = CardFaceReads.face(pick.vehicleId)
        async let r = CardFoilReads.recipe(pick.vehicleId)
        (face, foil) = await (f, r)
        foil = await Self.override(foil)
        item = pick
    }

    /// NUKE_DEBUG_CARD_SET=<card_foil_sets.key> and NUKE_DEBUG_CARD_TIER=<card_foil_parallels.tier> draw this car in
    /// another set's pattern and another tier's metal and mark, from the rule rows, so every material can be judged.
    private static func override(_ recipe: CardFoilRecipe?) async -> CardFoilRecipe? {
        let env = ProcessInfo.processInfo.environment
        guard var r = recipe else { return nil }
        if let key = env["NUKE_DEBUG_CARD_SET"],
           let sets: [CardFoilSet] = try? await SupabaseService.client.from("card_foil_sets")
            .select("key,name,pattern,rule,year_min,year_max").eq("key", value: key).execute().value,
           let set = sets.first {
            r = r.with(pattern: set.pattern, setName: set.name)
        }
        if let tier = env["NUKE_DEBUG_CARD_TIER"],
           let ps: [CardFoilParallel] = try? await SupabaseService.client.from("card_foil_parallels")
            .select("tier,key,name,pattern,sat,ink_amount,gold,strength,rule").eq("tier", value: tier).execute().value,
           let par = ps.first {
            r = r.retiered(par)
        }
        return r
    }
}
#endif
