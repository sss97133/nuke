import SwiftUI

// The print layers every frame is built from (CardPrint.metal does the grain). One light, from the top left, for
// every bevel, plate and window, so the six frames read as cards printed on one press.
//
// Bottom to top: board (die-cut stock, white core at the edge) → border ink → field screen (the era's pattern,
// card_foil_sets.pattern) → metal bands → plates (name bar, type line, text box: their own stock, keyline and bevel)
// → the art window (sunk under the frame, its edges shaded) → type (rich black ink, pressed into light plates) →
// foil (CardFoil.metal, photos and foiled bands only) → varnish (a static gloss and the card's edge).
//
// The layer inventory, with the fact behind each, is the rule table card_frame_layers.

/// Inks the press holds. Printed 63 x 88 card: fixed ink, not semantic colour.
enum CardInk {
    /// Rich black: process black over a cyan underlay, never pure black.
    static let black = Color(red: 0.105, green: 0.098, blue: 0.094)  // native-first-allow: printed 63x88 card (fixed ink and mm type)
    /// Coated board, a little warm.
    static let paper = Color(red: 0.972, green: 0.962, blue: 0.938)  // native-first-allow: printed 63x88 card (fixed ink and mm type)
    /// Uncoated text-box stock.
    static let parchment = Color(red: 0.948, green: 0.927, blue: 0.880)  // native-first-allow: printed 63x88 card (fixed ink and mm type)
    /// The board's core, seen at the die-cut edge.
    static let core = Color(red: 0.90, green: 0.89, blue: 0.86)  // native-first-allow: printed 63x88 card (fixed ink and mm type)
    static let silverHi = Color(red: 0.96, green: 0.965, blue: 0.97)  // native-first-allow: printed 63x88 card (fixed ink and mm type)
    static let silver = Color(red: 0.74, green: 0.75, blue: 0.77)  // native-first-allow: printed 63x88 card (fixed ink and mm type)
    static let silverLo = Color(red: 0.42, green: 0.43, blue: 0.46)  // native-first-allow: printed 63x88 card (fixed ink and mm type)
    static let goldHi = Color(red: 0.98, green: 0.90, blue: 0.62)  // native-first-allow: printed 63x88 card (fixed ink and mm type)
    static let gold = Color(red: 0.80, green: 0.64, blue: 0.30)  // native-first-allow: printed 63x88 card (fixed ink and mm type)
    static let goldLo = Color(red: 0.45, green: 0.33, blue: 0.12)  // native-first-allow: printed 63x88 card (fixed ink and mm type)
    /// The clock's red, on light stock and on dark.
    static let clockRed = Color(red: 0.74, green: 0.10, blue: 0.07)  // native-first-allow: printed 63x88 card (fixed ink and mm type)
    static let clockRedLight = Color(red: 1.0, green: 0.45, blue: 0.34)  // native-first-allow: printed 63x88 card (fixed ink and mm type)
    /// Near-black stocks for the dark frames.
    static let night = Color(red: 0.055, green: 0.058, blue: 0.075)  // native-first-allow: printed 63x88 card (fixed ink and mm type)
}

/// A metal ink: silver, gold, or one tinted by the make's ink.
struct CardMetal {
    let hi: Color, mid: Color, lo: Color

    static let silver = CardMetal(hi: CardInk.silverHi, mid: CardInk.silver, lo: CardInk.silverLo)
    static let gold = CardMetal(hi: CardInk.goldHi, mid: CardInk.gold, lo: CardInk.goldLo)
    static func tinted(_ ink: Color) -> CardMetal {
        CardMetal(hi: ink.mix(with: .white, by: 0.7), mid: ink.mix(with: .white, by: 0.25), lo: ink.mix(with: .black, by: 0.5))
    }

    /// Metal by the foil's parallel: gold on the gold and higher parallels, else silver.
    static func forTier(_ foil: CardFoilRecipe?) -> CardMetal {
        guard let foil else { return .silver }
        return foil.gold > 0.3 || ["grail", "one_off"].contains(foil.tier) ? .gold : .silver
    }

    /// The sheen across a band, lit from the top left.
    var sheen: LinearGradient {
        LinearGradient(stops: [.init(color: hi, location: 0), .init(color: mid, location: 0.38),
                               .init(color: hi.mix(with: mid, by: 0.4), location: 0.55), .init(color: lo, location: 1)],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

extension TradingCardPrint {
    /// The era's field pattern (card_foil_sets.pattern: 5 Brass guilloche ... 12 Speckle), or the halftone tint.
    var fieldPattern: Float { Float(foil?.pattern ?? 0) }
    /// A seed for this car's press sheet, so two cars' ink mottle differs.
    var sheetSeed: Float {
        let h = (face?.vehicleId.uuidString ?? item.title).unicodeScalars.reduce(UInt32(7)) { ($0 &* 31) &+ $1.value }
        return Float(h % 997) / 9.97
    }
}

extension View {
    /// Ink laid on board: press-sheet mottle and paper tooth.
    func printInk(_ k: CardKit, mottle: Float = 0.035, tooth: Float = 0.05, seed: Float = 0) -> some View {
        colorEffect(ShaderLibrary.nukeCardInk(.float(Float(k.u)), .float(k.print.sheetSeed + seed),
                                               .float(mottle), .float(tooth)))
    }

    /// The era's pattern screened in the frame's ink. contrast > 0 darkens, < 0 lightens. Centre in mm.
    func printField(_ k: CardKit, contrast: Float, center: CGPoint = CGPoint(x: 31.5, y: 30)) -> some View {
        colorEffect(ShaderLibrary.nukeCardField(.float(Float(k.u)), .float(k.print.fieldPattern), .float(contrast),
                                                 .float(Float(center.x)), .float(Float(center.y))))
    }

    /// Brushed metal ink, streaked along `angle` degrees. `size` is the band's box in mm (for the sheen).
    func printMetal(_ k: CardKit, angle: Double = 0, w: CGFloat, h: CGFloat, seed: Float = 0) -> some View {
        colorEffect(ShaderLibrary.nukeCardMetal(.float(Float(k.u)), .float(Float(angle * .pi / 180)),
                                                 .float(k.print.sheetSeed + seed), .float2(Float(k.mm(w)), Float(k.mm(h)))))
    }
}

/// A plate's bevel: a hairline lit on the top-left edges, shaded on the bottom-right, inside a dark keyline.
/// `raised` plates catch the light at the top; sunk ones (a window, a recess) at the bottom.
struct CardBevel<S: InsettableShape>: View {
    let shape: S
    let u: CGFloat
    var raised = true
    var keyline: Color = CardInk.black.opacity(0.55)
    var depth: CGFloat = 0.32   // mm

    var body: some View {
        let light = Color.white.opacity(raised ? 0.75 : 0.35)
        let shade = Color.black.opacity(raised ? 0.38 : 0.5)
        ZStack {
            shape.inset(by: depth * u * 0.5)
                .strokeBorder(LinearGradient(colors: raised ? [light, light.opacity(0.2), shade.opacity(0.4), shade]
                                                            : [shade, shade.opacity(0.4), light.opacity(0.2), light],
                                             startPoint: .topLeading, endPoint: .bottomTrailing),
                              lineWidth: depth * u)
            shape.strokeBorder(keyline, lineWidth: max(0.5, 0.12 * u))
        }
        .allowsHitTesting(false)
    }
}

/// The shading a window's edges cast inward: the frame stands above the art by the board's thickness.
struct CardWindowShade: View {
    let u: CGFloat
    var body: some View {
        ZStack(alignment: .topLeading) {
            LinearGradient(colors: [.black.opacity(0.42), .clear], startPoint: .top, endPoint: .bottom)
                .frame(height: 1.1 * u)
            LinearGradient(colors: [.black.opacity(0.3), .clear], startPoint: .leading, endPoint: .trailing)
                .frame(width: 0.8 * u)
            LinearGradient(colors: [.clear, .white.opacity(0.18)], startPoint: .top, endPoint: .bottom)
                .frame(height: 0.5 * u)
                .frame(maxHeight: .infinity, alignment: .bottom)
        }
        .allowsHitTesting(false)
    }
}

extension CardKit {
    /// A printed plate: its own stock (ink with tooth), a bevel and a keyline.
    func plate<S: InsettableShape>(_ shape: S, _ fill: Color, raised: Bool = true, keyline: Color? = nil,
                                   seed: Float = 1) -> some View {
        shape.fill(fill)
            .printInk(self, mottle: 0.02, tooth: 0.06, seed: seed)
            .overlay(CardBevel(shape: shape, u: u, raised: raised, keyline: keyline ?? CardInk.black.opacity(0.55)))
    }

    /// A metal band in a shape's outline, `width` mm wide, brushed and bevelled.
    func metalBand<S: InsettableShape>(_ shape: S, _ metal: CardMetal, width: CGFloat, w: CGFloat, h: CGFloat,
                                       angle: Double = 0) -> some View {
        ZStack {
            shape.strokeBorder(metal.sheen, lineWidth: mm(width))
                .printMetal(self, angle: angle, w: w, h: h)
            CardBevel(shape: shape, u: u, raised: true, keyline: metal.lo.mix(with: .black, by: 0.5), depth: 0.22)
            CardBevel(shape: shape.inset(by: mm(width)), u: u, raised: false, keyline: metal.lo.mix(with: .black, by: 0.4),
                      depth: 0.18)
        }
        .allowsHitTesting(false)
    }

    /// The art window: the photos sized and clipped, sunk under the frame with shaded edges and a keyline.
    func window(_ art: AnyView, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> some View {
        art.frame(width: mm(w), height: mm(h)).clipped()
            .overlay(CardWindowShade(u: u).allowsHitTesting(false))
            .overlay(Rectangle().strokeBorder(CardInk.black.opacity(0.8), lineWidth: max(0.6, 0.15 * u)).allowsHitTesting(false))
            .offset(x: mm(x), y: mm(y))
    }

    /// A metal frame around a window: `band` mm of brushed metal outside the art's box.
    func windowFrame(_ metal: CardMetal, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, band: CGFloat = 0.9)
        -> some View {
        metalBand(Rectangle(), metal, width: band, w: w + 2 * band, h: h + 2 * band)
            .box(self, x - band, y - band, w + 2 * band, h + 2 * band)
    }

    /// A thin rule printed in ink, `weight` in mm.
    func rule(_ color: Color = CardInk.black.opacity(0.35), weight: CGFloat = 0.12) -> some View {
        Rectangle().fill(color).frame(height: max(0.5, mm(weight)))
    }

    /// A double rule (a heavy line over a hairline), the way a text box is ruled off.
    func doubleRule(_ color: Color = CardInk.black.opacity(0.45)) -> some View {
        VStack(spacing: mm(0.25)) {
            rule(color, weight: 0.18)
            rule(color.opacity(0.6), weight: 0.08)
        }
    }
}

/// Type pressed into a light plate (letterpress): a highlight a hair below each stroke. On a dark plate (`raised`),
/// the ink stands up: the highlight sits above.
struct PressedType<Content: View>: View {
    let u: CGFloat
    var raised = false
    @ViewBuilder let content: () -> Content

    var body: some View {
        let d = max(0.5, 0.09 * u)
        content()
            .background(
                content().foregroundStyle(Color.white.opacity(raised ? 0.28 : 0.6))
                    .offset(y: raised ? -d : d)
                    .accessibilityHidden(true)
            )
    }
}

/// The varnish over the whole card: a static gloss from the top-left light, a faint falloff toward the edges where
/// the coated board curls, and the white core at the die-cut edge. Never redraws on tilt.
struct CardVarnish: View {
    let u: CGFloat
    var dark = false

    var body: some View {
        ZStack {
            LinearGradient(stops: [.init(color: .white.opacity(dark ? 0.10 : 0.16), location: 0),
                                   .init(color: .white.opacity(0.0), location: 0.34),
                                   .init(color: .white.opacity(0.0), location: 0.72),
                                   .init(color: .white.opacity(dark ? 0.05 : 0.08), location: 1)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
                .blendMode(.screen)
            RadialGradient(colors: [.clear, .black.opacity(dark ? 0.0 : 0.05)], center: .center,
                           startRadius: 20 * u, endRadius: 52 * u)
            RoundedRectangle(cornerRadius: 3.2 * u, style: .continuous)
                .strokeBorder(CardInk.core.opacity(dark ? 0.55 : 0.9), lineWidth: max(0.6, 0.22 * u))
            RoundedRectangle(cornerRadius: 3.2 * u, style: .continuous)
                .inset(by: 0.22 * u)
                .strokeBorder(Color.black.opacity(0.12), lineWidth: 0.5)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The set mark: the set's symbol (its initial, card_foil_sets by era) on a cut badge, filled by rarity the way a set
/// symbol is (black common, silver uncommon, gold rare, orange-red for the top tiers; vehicle_card_scarcity).
struct CardSetMark: View {
    let k: CardKit
    var size: CGFloat = 3.2   // mm

    var body: some View {
        // No foil read, no set: no mark (never a letter no row backs).
        if let foil = k.print.foil { mark(foil) }
    }

    private func mark(_ foil: CardFoilRecipe) -> some View {
        let tier = foil.tier
        let badge = ChamferShape(cut: k.mm(size * 0.28))
        let dark = tier == "common"
        return ZStack {
            badge.fill(fill(tier)).printInk(k, mottle: 0.02, tooth: 0.03, seed: 9)
            badge.strokeBorder(CardInk.black.opacity(0.85), lineWidth: max(0.5, k.mm(0.14)))
            // The car's cabinet (card_cohort: 1 top case … 5 commons), never the era's initial; a dash until folded.
            Text(k.cohort.map { String($0.cabinet) } ?? "–")
                .font(.system(size: k.mm(size * 0.62), weight: .black, design: .serif))  // native-first-allow: printed 63x88 card (fixed ink and mm type)
                .foregroundStyle(dark ? Color.white : CardInk.black.opacity(tier == "unrated" ? 0.6 : 1))
        }
        .frame(width: k.mm(size), height: k.mm(size))
        .overlay(CardBevel(shape: badge, u: k.u, raised: true, keyline: .clear, depth: 0.16))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(NukeDisplay.joined([k.cohort?.cohortLabel, k.cohort?.cabinetLabel, foil.tierLabel]) ?? foil.tierLabel))
    }

    private func fill(_ tier: String?) -> AnyShapeStyle {
        switch tier {
        case "common": return AnyShapeStyle(CardInk.black)
        case "unrated": return AnyShapeStyle(CardInk.paper)  // no cited production: an unfilled mark, never a rarity
        case "uncommon": return AnyShapeStyle(CardMetal.silver.sheen)
        case "rare": return AnyShapeStyle(CardMetal.gold.sheen)
        case "ultra", "grail", "one_off":
            return AnyShapeStyle(LinearGradient(colors: [Color(red: 1, green: 0.62, blue: 0.3), Color(red: 0.78, green: 0.22, blue: 0.08)],  // native-first-allow: printed 63x88 card (fixed ink and mm type)
                                                startPoint: .topLeading, endPoint: .bottomTrailing))
        default: return AnyShapeStyle(CardInk.paper)
        }
    }
}
