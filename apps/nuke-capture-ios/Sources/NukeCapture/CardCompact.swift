// CardCompact.swift — the printed card under its full size.
//
// The creature, battle, stages, house and arcane frames place their zones in millimetre boxes (TradingCard.swift),
// and card type never prints under 10.5 pt (CardKit.font). Under the full step the boxes shrink and the type does
// not, so the text is cut, wraps inside words and runs off the card (House, which gates its zones by size, still cut
// "No reserve" to "No res…" in its corner box and shrank its name to 5.8 pt in a two-across cell). Below the step that
// prints every ranked zone (card_density_steps × card_zone_doctrine.density_rank) those five frames print this body:
//   - only the zones the step allows (CardKit.prints), so a two-across browse cell (189 pt, 3.0 pt/mm, the thumb
//     step) prints art, state, name, price, the analysis bar and the source;
//   - stacked in the order the frame's own rows give them (card_frame_layers, top to bottom), each block as tall as
//     its text, the art taking the height that is left;
//   - in the frame's own border, stock and inks.
// Nothing here has a line limit that can end in an ellipsis: a name wraps to the lines it needs and the art gives up
// the height. Tech already flows and gates its zones itself.

import SwiftUI

extension CardKit {
    /// Every ranked zone prints at this size, so the frame's own millimetre layout holds its text.
    var printsEveryZone: Bool { densityStep.max_density_rank >= (density.ranks.values.max() ?? 0) }
}

extension TradingCardFrame {
    /// The frame stacks its zones and gates them by size itself (TradingCard.swift), or, graded, draws whole in its
    /// slab; the others print CardCompactBody under the full step.
    var flowsItself: Bool { self == .tech || self == .graded }

    /// The zone key this frame prints the horsepower figure under (doctrine zone `figure`), or nil when the frame has
    /// no such zone (TradingCardFrame.printedZones).
    var figureZone: String? {
        switch self {
        case .creature, .battle, .tech: return "figure"
        case .stages: return "level"
        case .house, .arcane, .graded: return nil
        }
    }
}

/// The compact stack's order, from the frame's layer rows.
enum CardCompactOrder {
    enum Block: String, CaseIterable, Sendable { case name, art, price, foot }

    /// The frame zone each stacked block stands for (card_frame_layers.zone_key).
    private static let zone: [(Block, String)] = [(.name, "name"), (.art, "art"), (.price, "move")]

    /// Name, art and price in the order the frame's rows place them from the top of the card (the row's y, then its
    /// print order); the foot (source and rarity mark) is the card's last line in every frame. A frame with a row
    /// missing keeps the built-in order.
    nonisolated static func blocks(_ frame: TradingCardFrame, layers: [CardFrameLayer]) -> [Block] {
        let own = layers.filter { $0.frame_key == frame.rawValue }
        let placed: [(Block, Double, Int)] = zone.compactMap { block, key in
            own.filter { $0.zone_key == key }.map { ($0.y_mm, $0.ord) }.min { $0 < $1 }.map { (block, $0.0, $0.1) }
        }
        guard placed.count == zone.count else { return builtIn[frame] ?? [.name, .art, .price, .foot] }
        return placed.sorted { ($0.1, $0.2) < ($1.1, $1.2) }.map(\.0) + [.foot]
    }

    /// The order the live rows gave on 2026-12-04 (card_frame_layers, run card-zone-doctrine-20261204): battle prints
    /// its name banner under the art, the others over it.
    nonisolated static let builtIn: [TradingCardFrame: [Block]] = [
        .creature: [.name, .art, .price, .foot],
        .battle: [.art, .name, .price, .foot],
        .stages: [.name, .art, .price, .foot],
        .house: [.name, .art, .price, .foot],
        .arcane: [.name, .art, .price, .foot],
    ]
}

/// The doctrine zones the compact body prints at a size, in print order: what a card this wide is allowed to carry.
enum CardCompactZones {
    /// Every doctrine zone the compact body can print. Engagement is the Tech frame's row and is not printed here.
    nonisolated static let printable = ["art", "state", "name", "price", "analysis", "source", "figure", "make",
                                        "location", "specs", "set"]

    nonisolated static func printed(_ frame: TradingCardFrame, u: CGFloat, rules: CardDensity.Rules) -> [String] {
        let step = CardDensity.step(u: u, in: rules)
        return printable.filter { zone in
            if zone == "figure", frame.figureZone == nil { return false }
            return (rules.ranks[zone] ?? 9) <= step.max_density_rank
        }
    }
}

/// One frame's inks and plates for the compact body: its own stock and type, nothing invented.
struct CardCompactStyle {
    /// Card edge to the stack, in mm.
    var inset: CGFloat
    /// Type printed straight on the field (the foot line).
    var fieldInk: Color
    var nameInk: Color
    var nameDesign: Font.Design = .default
    var nameWidth: Font.Width = .standard
    var nameItalic = false
    var nameUpper = false
    /// The name is outlined in rich black (the battle banner's type): it reads on a pale make's ink.
    var nameOutlined = false
    /// Type on the price panel.
    var panelInk: Color
    var panelSoft: Color
    var panelDesign: Font.Design = .default
    var band: Color
    var clock: Color
    /// Dark stock under light type, light stock under dark type.
    var fieldGround: ColorScheme {
        var white: CGFloat = 0
        UIColor(fieldInk).getWhite(&white, alpha: nil)
        return white > 0.5 ? .dark : .light
    }
}

/// The millimetre-box frames below their full size.
struct CardCompactBody: View {
    let k: CardKit
    let frame: TradingCardFrame
    let art: AnyView

    /// The least height the art keeps, in mm: what the text blocks must leave it.
    static let artFloor: CGFloat = 16

    /// card_frame_layers, read once per launch (CardFrameLayers); the built-in order until it arrives.
    @State private var layers: [CardFrameLayer] = []

    private var p: TradingCardPrint { k.print }

    var body: some View {
        let s = style
        ZStack(alignment: .topLeading) {
            board
            stack(s, artHeight: nil)
                .padding(k.mm(s.inset))
                .frame(width: k.mm(63), height: k.mm(88))
        }
        .task { layers = await CardFrameLayers.all() }
    }

    /// The stack at its own height with the art at its floor, and the height the card gives it: the stack fits when
    /// the first is no more than the second (CardCompactTests measures it for every frame at 189 pt).
    var fit: (stack: AnyView, room: CGFloat) {
        let s = style
        return (AnyView(stack(s, artHeight: k.mm(Self.artFloor)).frame(width: k.mm(63 - 2 * s.inset))
                    .fixedSize(horizontal: false, vertical: true)),
                k.mm(88 - 2 * s.inset))
    }

    private func stack(_ s: CardCompactStyle, artHeight: CGFloat?) -> some View {
        VStack(spacing: k.mm(0.9)) {
            ForEach(CardCompactOrder.blocks(frame, layers: layers), id: \.self) { block in
                switch block {
                case .name: nameBlock(s)
                case .art:
                    if let artHeight { Color.clear.frame(height: artHeight) } else { artBlock(s) }
                case .price: priceBlock(s)
                case .foot: footBlock(s)
                }
            }
        }
    }

    // MARK: Stock and border (each frame's own, as its full layout prints them)

    @ViewBuilder private var board: some View {
        switch frame {
        case .house, .graded:  // graded draws whole in its slab (flowsItself); never compact
            // Border ink, the paper inside it and the inked keyline a hair inside the paper.
            p.ink.mix(with: .black, by: 0.1)
                .printField(k, contrast: 0.1, center: CGPoint(x: 31.5, y: 88))
                .printInk(k, mottle: 0.05, tooth: 0.05)
            CardInk.paper.printInk(k, mottle: 0.012, tooth: 0.035, seed: 2)
                .overlay(CardBevel(shape: Rectangle(), u: k.u, raised: false, keyline: CardInk.black.opacity(0.45), depth: 0.25))
                .box(k, 2, 2, 59, 84)
            Rectangle().strokeBorder(p.ink.mix(with: .black, by: 0.2).opacity(0.85), lineWidth: max(0.5, k.mm(0.14)))
                .allowsHitTesting(false)
                .box(k, 2.8, 2.8, 57.4, 82.4)
        case .creature, .tech:
            let metal = CardMetal.forTier(p.foil)
            let field = RoundedRectangle(cornerRadius: k.mm(1.6), style: .continuous)
            Rectangle().fill(metal.sheen).printMetal(k, angle: 90, w: 63, h: 88)
            field
                .fill(LinearGradient(colors: [p.ink.mix(with: .white, by: 0.74), p.ink.mix(with: .white, by: 0.5),
                                              p.ink.mix(with: .white, by: 0.38)],
                                     startPoint: .top, endPoint: .bottom))
                .printField(k, contrast: 0.075, center: CGPoint(x: 31.5, y: 26))
                .printInk(k)
                .overlay(CardBevel(shape: field, u: k.u, raised: false,
                                   keyline: p.ink.mix(with: .black, by: 0.55).opacity(0.7), depth: 0.35))
                .box(k, 2.6, 2.6, 57.8, 82.8)
        case .battle:
            let metal = CardMetal.tinted(p.ink)
            CardInk.night
                .printField(k, contrast: -0.07, center: CGPoint(x: 31.5, y: 34))
                .printInk(k, mottle: 0.05, tooth: 0.06)
            BurstShape().fill(p.ink.opacity(0.2)).printInk(k, mottle: 0.08, tooth: 0.04, seed: 2).box(k, 0, 0, 63, 88)
            k.metalBand(ChamferShape(cut: k.mm(5)), metal, width: 1.8, w: 61.4, h: 86.4, angle: 45)
                .cardFoil(p.foil, sheet: 97, moves: true)
                .box(k, 0.8, 0.8, 61.4, 86.4)
        case .stages:
            let metal = CardMetal.forTier(p.foil)
            p.ink.mix(with: .black, by: 0.2)
                .printField(k, contrast: 0.12, center: CGPoint(x: 31.5, y: 44))
                .printInk(k, mottle: 0.05, tooth: 0.05)
            k.metalBand(Rectangle(), metal, width: 0.8, w: 58.2, h: 83.2).box(k, 2.4, 2.4, 58.2, 83.2)
            CardInk.night.printInk(k, mottle: 0.04, tooth: 0.05, seed: 2).box(k, 3.2, 3.2, 56.6, 81.6)
        case .arcane:
            let frameShape = RoundedRectangle(cornerRadius: k.mm(1.2))
            CardInk.black.printInk(k, mottle: 0.03, tooth: 0.05)
            frameShape
                .fill(LinearGradient(colors: [p.ink.mix(with: .white, by: 0.2), p.ink, p.ink.mix(with: .black, by: 0.4)],
                                     startPoint: .top, endPoint: .bottom))
                .printField(k, contrast: 0.16, center: CGPoint(x: 31.5, y: 30))
                .printInk(k, mottle: 0.09, tooth: 0.08, seed: 2)
                .overlay(CardBevel(shape: frameShape, u: k.u, raised: true, keyline: CardInk.black, depth: 0.3))
                .box(k, 3, 3, 57, 82)
        }
    }

    private var style: CardCompactStyle {
        switch frame {
        case .house, .graded:
            return CardCompactStyle(inset: 3.6, fieldInk: CardInk.black.opacity(0.75), nameInk: CardInk.black,
                                    panelInk: CardInk.black, panelSoft: CardInk.black.opacity(0.6),
                                    band: p.ink.mix(with: .black, by: 0.2).opacity(0.6), clock: CardInk.clockRed)
        case .creature, .tech:
            return CardCompactStyle(inset: 4.4, fieldInk: CardInk.black.opacity(0.75), nameInk: CardInk.black,
                                    nameDesign: .rounded, panelInk: CardInk.black, panelSoft: CardInk.black.opacity(0.62),
                                    band: p.ink.mix(with: .black, by: 0.2).opacity(0.6), clock: CardInk.clockRed)
        case .battle:
            return CardCompactStyle(inset: 4.2, fieldInk: CardMetal.tinted(p.ink).hi.opacity(0.85), nameInk: .white,
                                    nameWidth: .condensed, nameItalic: true, nameUpper: true, nameOutlined: true,
                                    panelInk: .white, panelSoft: .white.opacity(0.72),
                                    band: p.ink.mix(with: .white, by: 0.45), clock: CardInk.clockRedLight)
        case .stages:
            return CardCompactStyle(inset: 4.2, fieldInk: .white.opacity(0.8), nameInk: .white,
                                    nameWidth: .condensed, nameItalic: true, nameUpper: true,
                                    panelInk: CardInk.black, panelSoft: CardInk.black.opacity(0.6),
                                    band: p.ink.mix(with: .black, by: 0.2).opacity(0.6), clock: CardInk.clockRed)
        case .arcane:
            return CardCompactStyle(inset: 4.6, fieldInk: .white.opacity(0.85), nameInk: CardInk.black,
                                    nameDesign: .serif, panelInk: CardInk.black, panelSoft: CardInk.black.opacity(0.6),
                                    panelDesign: .serif, band: p.ink.mix(with: .black, by: 0.2).opacity(0.6),
                                    clock: CardInk.clockRed)
        }
    }

    // MARK: Name (doctrine: the model line whole, the year with it; the make's mark at its right edge)

    private func nameBlock(_ s: CardCompactStyle) -> some View {
        let name = s.nameUpper ? p.name.uppercased() : p.name
        let font = k.font(4.0, .heavy, s.nameDesign, width: s.nameWidth, italic: s.nameItalic)
        return VStack(alignment: .leading, spacing: 0) {
            // The model line takes the plate's whole width and the lines it needs.
            k.name(
                Group {
                    if s.nameOutlined {
                        OutlinedText(text: name, font: font, fill: s.nameInk, stroke: CardInk.black, width: 1)
                    } else {
                        Text(name).font(font)
                    }
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            )
            // The year under it; the horsepower and the make's mark at the plate's right edge when the step prints them.
            HStack(alignment: .center, spacing: k.mm(1.2)) {
                if let y = p.year {
                    k.name(Text(y).font(k.font(1.5, .bold, s.nameDesign)).monospacedDigit().opacity(0.72))
                        .accessibilityHidden(true)
                }
                Spacer(minLength: 0)
                if k.prints("figure"), let key = frame.figureZone, let h = p.headline {
                    k.zone(key, HStack(alignment: .firstTextBaseline, spacing: k.mm(0.5)) {
                        Text(h.label).font(k.font(1.5, .heavy))
                        Text(h.value).font(k.font(2.4, .heavy, s.nameDesign)).monospacedDigit()
                    }
                    .fixedSize()
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text("\(h.label) \(h.value)")))
                }
                if k.prints("make"), let m = p.make { k.makeMark(m, height: 2.8, maxWidth: 16) }
            }
        }
        .foregroundStyle(s.nameInk)
        .padding(.horizontal, k.mm(1.8)).padding(.vertical, k.mm(0.9))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(namePlate)
    }

    @ViewBuilder private var namePlate: some View {
        switch frame {
        case .creature, .tech, .house, .graded:
            // The creature and the house print the name on the field (the house on its paper): no plate.
            Color.clear
        case .battle:
            let metal = CardMetal.tinted(p.ink)
            Rectangle().fill(LinearGradient(colors: [p.ink.mix(with: .black, by: 0.1), p.ink.mix(with: .black, by: 0.6)],
                                            startPoint: .leading, endPoint: .trailing))
                .printInk(k, mottle: 0.05, tooth: 0.05, seed: 3)
                .overlay(Rectangle().strokeBorder(metal.sheen, lineWidth: k.mm(0.45)))
        case .stages:
            Rectangle().fill(LinearGradient(colors: [p.ink.mix(with: .black, by: 0.05), p.ink.mix(with: .black, by: 0.6)],
                                            startPoint: .leading, endPoint: .trailing))
                .printField(k, contrast: 0.1)
                .printInk(k, mottle: 0.04, tooth: 0.05, seed: 3)
                .overlay(CardBevel(shape: Rectangle(), u: k.u, raised: true, keyline: CardInk.black, depth: 0.25))
        case .arcane:
            let shape = RoundedRectangle(cornerRadius: k.mm(2.2), style: .continuous)
            k.plate(shape, p.ink.mix(with: .white, by: 0.72), keyline: CardInk.black.opacity(0.75))
        }
    }

    // MARK: Art, with the state plate on its top corner (doctrine: the mark and the running clock print together)

    private func artBlock(_ s: CardCompactStyle) -> some View {
        art.frame(maxWidth: .infinity, maxHeight: .infinity)
            .frame(minHeight: k.mm(Self.artFloor))
            .clipped()
            .overlay(CardWindowShade(u: k.u))
            .overlay(Rectangle().strokeBorder(CardInk.black.opacity(0.8), lineWidth: max(0.6, k.mm(0.15)))
                .allowsHitTesting(false))
            .overlay(alignment: .topLeading) { statePlate.padding(k.mm(0.8)) }
    }

    /// The state plate in the state palette's inks (card_zone_palettes), as the Tech frame prints it: the mark, then
    /// the clock while it runs; on two lines when one is wider than the art.
    private var statePlate: some View {
        TimelineView(ExploreClockSchedule(ends: p.item.endsAt)) { ctx in
            let now = ServerClock.now(ctx.date)
            let row = CardZonePalettes.row("state", CardZonePalettes.stateCase(p.item, now: now), in: k.palettes)
            let fill = CardZonePalettes.color(row?.fill_hex, makeInk: p.ink.mix(with: .black, by: 0.3)) ?? p.ink
            let ink = CardZonePalettes.color(row?.ink_hex, makeInk: .white) ?? .white
            let accent = CardZonePalettes.color(row?.accent_hex, makeInk: .white) ?? .white
            let running = k.hasClock && p.item.endsAt.map({ $0 > now }) == true && !p.item.liveStatusUnavailable
            ViewThatFits(in: .horizontal) {
                HStack(spacing: k.mm(1)) {
                    k.stateMark(uppercased: true).foregroundStyle(ink)
                    if running {
                        Rectangle().fill(.white.opacity(0.4)).frame(width: max(0.5, k.mm(0.15)), height: k.mm(2.4))
                        k.clock(CardClockText(item: p.item).foregroundStyle(accent).monospacedDigit())
                    }
                }
                .fixedSize()
                VStack(alignment: .leading, spacing: 0) {
                    k.stateMark(uppercased: true).foregroundStyle(ink)
                    if running { k.clock(CardClockText(item: p.item).foregroundStyle(accent).monospacedDigit()) }
                }
                .fixedSize()
            }
            .font(k.font(1.5, .heavy))
            .padding(.horizontal, k.mm(1.4)).padding(.vertical, k.mm(0.5))
            .background(k.plate(ChamferShape(cut: k.mm(0.8)), fill, keyline: CardInk.black))
        }
    }

    // MARK: Price, and what the step allows under it

    private func priceBlock(_ s: CardCompactStyle) -> some View {
        let label = CardPriceLabel(item: p.item).font(k.font(1.5, .semibold, s.panelDesign)).foregroundStyle(s.panelSoft)
        let amount = Text(k.amountText)
            .font(k.font(p.hasAmountNumber ? 4.4 : 3.6, .heavy, s.panelDesign)).monospacedDigit().foregroundStyle(s.panelInk)
        return VStack(alignment: .leading, spacing: k.mm(0.6)) {
            k.price(
                // Label beside the amount (doctrine: price); the label over the amount when the line is too narrow.
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: k.mm(1.2)) {
                        label.fixedSize()
                        amount.fixedSize()
                    }
                    VStack(alignment: .leading, spacing: 0) {
                        label.fixedSize(horizontal: false, vertical: true)
                        amount.fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            )
            if k.prints("analysis") {
                if k.densityStep.compact_analysis {
                    if let a = p.analysis {
                        k.zone("analysis", CardAnalysisBar(a: a, u: k.u, ink: s.panelInk, band: s.band)
                            .frame(height: max(k.mm(1.9), 6))
                            .frame(maxWidth: .infinity)
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(Text(a.accessibility)))
                    }
                } else if p.analysis != nil {
                    k.analysis(ink: s.panelInk, soft: s.panelSoft, band: s.band, size: 1.5)
                } else if let phrase = p.phrase {
                    k.zone("analysis", Text(phrase).font(k.font(1.5, .medium, s.panelDesign)).foregroundStyle(s.panelSoft)
                        .fixedSize(horizontal: false, vertical: true))
                }
            }
            if k.prints("location"), let loc = p.item.location {
                k.zone("move2", Label { Text(loc) } icon: { Image(systemName: "mappin.and.ellipse") }
                    .labelStyle(.titleAndIcon)
                    .font(k.font(1.5, .semibold, s.panelDesign)).foregroundStyle(s.panelSoft)
                    .fixedSize(horizontal: false, vertical: true))
            }
            if k.prints("specs") { specLines(s) }
        }
        .padding(.horizontal, k.mm(1.8)).padding(.vertical, k.mm(1))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(pricePanel)
    }

    /// Whole specs, one a line (doctrine: specs print whole). Printed only by a step that ranks specs in and is still
    /// not the full step; card_density_steps has no such row today.
    private func specLines(_ s: CardCompactStyle) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(p.cells(3, claims: 1).enumerated()), id: \.offset) { _, stat in
                k.zone(CardFace.zone(of: stat), stat: stat, HStack(alignment: .firstTextBaseline, spacing: k.mm(0.8)) {
                    Text(stat.label).font(k.font(1.5, .semibold, s.panelDesign)).foregroundStyle(s.panelSoft).fixedSize()
                    Text(stat.value).font(k.font(1.5, .regular, s.panelDesign)).foregroundStyle(s.panelInk)
                        .fixedSize(horizontal: false, vertical: true)
                })
            }
        }
    }

    @ViewBuilder private var pricePanel: some View {
        switch frame {
        case .house, .graded:
            // The house prints its price on the paper, under its double rule.
            VStack(spacing: 0) {
                k.doubleRule(p.ink.mix(with: .black, by: 0.25).opacity(0.85)).frame(height: k.mm(0.6))
                Spacer(minLength: 0)
            }
        case .creature, .tech:
            k.plate(Rectangle(), CardInk.parchment.mix(with: p.ink, by: 0.06), raised: false,
                    keyline: p.ink.mix(with: .black, by: 0.45).opacity(0.75))
        case .battle:
            k.plate(ChamferShape(cut: k.mm(2)), CardInk.night.mix(with: p.ink, by: 0.12), raised: false,
                    keyline: CardMetal.tinted(p.ink).mid.opacity(0.7))
        case .stages, .arcane:
            k.plate(Rectangle(), CardInk.parchment, raised: false, keyline: CardInk.black.opacity(0.8))
        }
    }

    // MARK: Foot (the venue's mark; the rarity mark stays at every size, its words only when the set zone prints)

    private func footBlock(_ s: CardCompactStyle) -> some View {
        HStack(spacing: k.mm(0.8)) {
            if k.prints("source") { k.sourceMark(height: max(2.6, 10 / k.u), on: s.fieldGround) }
            Spacer(minLength: k.mm(1))
            k.built(HStack(spacing: k.mm(0.6)) {
                if k.prints("set"), let line = NukeDisplay.joined([p.face?.cardNumber, p.builtLine]) {
                    Text(line).monospacedDigit().multilineTextAlignment(.trailing)
                        .fixedSize(horizontal: false, vertical: true)
                }
                CardSetMark(k: k, size: max(2.6, 9 / k.u))
            })
        }
        .font(k.font(1.4, .bold))
        .foregroundStyle(s.fieldInk)
        .padding(.horizontal, k.mm(0.6))
        .frame(maxWidth: .infinity)
    }
}
