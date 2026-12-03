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
        ScrollView {
            if let item {
                let frame = TradingCardFrame(rawValue: env["NUKE_DEBUG_CARD_FRAME"] ?? "") ?? .house
                let print = TradingCardPrint(item: item, face: face, foil: foil,
                                             rail: ExplorePriceRail.make(item: item, estimate: nil, fresh: false))
                TradingCard(frame: frame, print: print) {
                    NukePhoto(url: NukeImage.thumb(item.image, width: 1080), maxPixel: 1280)
                        .cardFoil(foil, live: item.kind == .live ? CardFoilLive.strength(endsAt: item.endsAt) : nil, sheet: 0)
                }
                .overlay { if env["NUKE_DEBUG_CARD_ZONEMAP"] == "1" { CardZoneMapOverlay(frame: frame) } }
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
            let w = r.with(parallel: CardFoilParallel(tier: par.tier, key: par.key, name: par.name, pattern: nil, sat: par.sat,
                                                      inkAmount: par.inkAmount, gold: par.gold, strength: par.strength, rule: par.rule))
            r = CardFoilRecipe(vehicleId: w.vehicleId, setKey: w.setKey, setName: w.setName, pattern: w.pattern, setRule: w.setRule,
                               setUrl: w.setUrl, ink: w.ink, inkName: w.inkName, inkBasis: w.inkBasis, inkRule: w.inkRule,
                               inkUrl: w.inkUrl, cutDeg: w.cutDeg, cutX: w.cutX, cutY: w.cutY, parallelKey: w.parallelKey,
                               parallelName: w.parallelName, sat: w.sat, inkAmount: w.inkAmount, gold: w.gold,
                               strength: w.strength, produced: w.produced, tier: tier, basis: w.basis,
                               productionUrl: w.productionUrl)
        }
        return r
    }
}
#endif
