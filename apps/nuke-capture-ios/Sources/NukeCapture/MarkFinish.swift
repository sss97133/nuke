// MarkFinish.swift — how a make's mark is printed. Owner, 2026-12-04: "the vector assets need to be aware what they
// are overlay on.. the blue ford, is stupid. it should be liquid metal or chrome metal and should reflect and be
// accelerometer run... the blue should not even really be an option... the vector assets should never have
// legibility issues".
//
// A mark is a mask, never its own colours. The mask is filled with chrome: a sky band, a hard horizon line and a
// ground band, per line of lettering. Over a plain light or dark surface the whole body is the opposite tone. Over a
// photograph, or where nothing is said, the body is a mirror: a light sky over a dark, warm ground, so one half of
// it reads on any ground, inside a thin dark keyline with a bright specular edge at the top left. The horizon and a
// highlight follow how the phone is held (FoilLight, the card foil's motion source); they rest under Reduce Motion,
// in Low Power Mode and on small marks.
//
// The numbers here are relative luminances (0 black ... 1 white, linear light). The legibility rule is held by
// MarkFinishTests: at every ground luminance the body, one of its bands, or the keyline keeps 3:1 against the ground.

import SwiftUI
import UIKit

/// What a mark is drawn over, as far as the place that draws it knows.
enum MarkGround: Equatable, Sendable {
    /// A light plain surface.
    case light
    /// A dark plain surface.
    case dark
    /// A photograph: any luminance, changing across the mark.
    case photo
    /// Nothing said. Drawn as over a photograph, which reads anywhere.
    case unknown
}

extension EnvironmentValues {
    /// The ground under any make mark drawn inside this view (MakeIdentityView reads it).
    @Entry var markGround: MarkGround = .unknown
}

extension View {
    /// Says what the make marks inside this view are drawn over.
    func markGround(_ ground: MarkGround) -> some View { environment(\.markGround, ground) }

    /// For marks on a plain system surface: the ground is light or dark with the colour scheme.
    func markGroundFollowsScheme() -> some View { modifier(MarkGroundFollowsScheme()) }
}

private struct MarkGroundFollowsScheme: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    func body(content: Content) -> some View {
        content.environment(\.markGround, scheme == .dark ? .dark : .light)
    }
}

/// One chrome tone and its edge, as luminances.
struct MarkFinish: Equatable, Sendable {
    enum Tone: Equatable, Sendable { case light, dark, mirror }
    let tone: Tone
    /// The sky band: the mask's top edge, and its brightest just above the horizon.
    let skyTop: Double
    let skyLow: Double
    /// The ground band: just under the horizon, and the mask's bottom edge.
    let groundHigh: Double
    let groundLow: Double
    /// The horizon line: a thin hard accent, dark on light chrome and a glint on dark chrome.
    let horizon: Double
    /// The keyline cut from the same mask, all the way round.
    let edge: Double
    /// How strong the moving highlight is (white, 0...1).
    let highlight: Double
    /// The bright bevel edge at the top left, inside the keyline. Nil where the finish has none.
    var specular: Double? = nil
    /// How warm the ground band is (0 neutral ... 1): the bounce of what the mark stands on. The sky stays neutral.
    var warmth: Double = 0

    /// Over a plain dark surface: the whole body is light.
    static let lightChrome = MarkFinish(tone: .light, skyTop: 0.78, skyLow: 0.97, groundHigh: 0.58, groundLow: 0.86,
                                        horizon: 0.10, edge: 0.02, highlight: 0.9)
    /// Over a plain light surface: the whole body is dark.
    static let darkChrome = MarkFinish(tone: .dark, skyTop: 0.012, skyLow: 0.05, groundHigh: 0.008, groundLow: 0.04,
                                       horizon: 0.20, edge: 0.95, highlight: 0.3)
    /// Over a photograph or an unknown ground: a mirror. The sky band reads on dark grounds, the ground band on
    /// light ones (every stop of it is 3:1 or more against white), and the keyline in between.
    static let chrome = MarkFinish(tone: .mirror, skyTop: 0.60, skyLow: 0.97, groundHigh: 0.03, groundLow: 0.26,
                                   horizon: 0.012, edge: 0.012, highlight: 0.9, specular: 0.98, warmth: 0.5)

    var skyBand: [Double] { [skyTop, skyLow] }
    var groundBand: [Double] { [groundHigh, groundLow] }
    /// The bands that make up the mark's area. The horizon line and the highlight are thin accents and are left out.
    var bands: [Double] { skyBand + groundBand }

    /// The body's worst contrast against a ground: the band closest to the ground's luminance.
    func bodyContrast(onGround ground: Double) -> Double {
        bands.map { MarkFinishRule.contrast($0, ground) }.min() ?? 1
    }

    /// The better half of the body against a ground, with no edge: the sky band's worst stop or the ground band's.
    func bandContrast(onGround ground: Double) -> Double {
        func worst(_ band: [Double]) -> Double { band.map { MarkFinishRule.contrast($0, ground) }.min() ?? 1 }
        return max(worst(skyBand), worst(groundBand))
    }

    /// The keyline against a ground. The specular edge covers half the outline and is not counted.
    func edgeContrast(onGround ground: Double) -> Double { MarkFinishRule.contrast(edge, ground) }

    /// What the eye gets on this ground: the whole body (a mirror: its better half), or failing that the keyline.
    func legibility(onGround ground: Double) -> Double {
        max(tone == .mirror ? bandContrast(onGround: ground) : bodyContrast(onGround: ground),
            edgeContrast(onGround: ground))
    }
}

enum MarkFinishRule {
    /// The least contrast a mark must keep against its ground (WCAG 2.2, 1.4.11: graphical objects).
    static let floor = 3.0
    /// At this ground luminance the two tones' bodies contrast equally; lighter grounds take dark chrome.
    static let turn = 0.209
    /// A mark shorter than this keeps its reflection still: the motion is not readable at that size, and a screen
    /// of small marks (a treemap, a list) would redraw with every reading of the sensor.
    static let movingHeight: CGFloat = 16

    /// WCAG contrast ratio of two relative luminances.
    static func contrast(_ a: Double, _ b: Double) -> Double {
        (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    /// The luminance of a ground seen through a black scrim of the given opacity (sRGB compositing): what a mark on
    /// the hero's scrim stands on when the photo under it has luminance `photo`.
    static func scrimGround(opacity: Double, photo: Double = 1) -> Double {
        let l = min(1, max(0, photo))
        let encoded = l <= 0.0031308 ? 12.92 * l : 1.055 * pow(l, 1 / 2.4) - 0.055
        let v = encoded * (1 - min(1, max(0, opacity)))
        return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
    }

    /// The finish for a ground whose luminance is known.
    static func finish(groundLuminance: Double) -> MarkFinish {
        groundLuminance >= turn ? .darkChrome : .lightChrome
    }

    /// The finish for what the call site said about its ground. A photograph and an unknown ground take the mirror,
    /// which reads on any ground.
    static func finish(for ground: MarkGround) -> MarkFinish {
        switch ground {
        case .light: return .darkChrome
        case .dark: return .lightChrome
        case .photo, .unknown: return .chrome
        }
    }

    /// What a mark's motion subscription must do to match whether it should follow the phone now.
    enum MotionChange: Equatable, Sendable { case attach, detach, none }

    /// Reconciles a mark's subscription with its eligibility. It runs when the mark appears, whenever `follows`
    /// changes while the mark stays on screen (a treemap zoom takes a mark across `movingHeight`; Reduce Motion is
    /// switched), and with `follows` false when the mark goes away.
    static func motionChange(follows: Bool, attached: Bool) -> MotionChange {
        if follows && !attached { return .attach }
        if !follows && attached { return .detach }
        return .none
    }

    /// Whether the reflection follows the phone.
    static func follows(height: CGFloat, reduceMotion: Bool, held: Bool) -> Bool {
        height >= movingHeight && !reduceMotion && !held
    }

    /// Where the horizon sits down a line of the mark (0 top ... 1 bottom) for a light position (FoilLight.vector,
    /// -1.4...1.4). At rest it is a little under the middle.
    static func horizon(light: CGPoint) -> Double {
        min(0.72, max(0.28, 0.55 + Double(light.y) * 0.14))
    }

    /// Where the highlight crosses the mark (0 leading ... 1 trailing) for a light position.
    static func highlightCentre(light: CGPoint) -> Double {
        min(1.1, max(-0.1, 0.5 + Double(light.x) * 0.36))
    }

    /// The keyline's reach in points for a mark of this height: a hairline that grows with the mark.
    static func edgeWidth(height: CGFloat) -> CGFloat {
        min(1.0, max(0.5, height / 30))
    }

    // MARK: Minimum size

    /// The least a mark's thin strokes, and the spaces between them, may render, in points: a pixel and a half on a
    /// 2x screen. On a named ground the body carries the contrast and this is the whole rule.
    static let minStroke = 0.75
    /// On a photograph or an unknown ground the keyline sits on both sides of every stroke and in every space: each
    /// must be at least this many times the keyline's reach, or the keyline is most of what is drawn.
    static let strokePerEdge = 1.5
    /// The name face (nameFont): its thin stroke, its tight spaces and its capital height, per point of font size.
    /// MarkFinishTests measures every make's name against the first two.
    static let textThinStroke = 0.095
    static let textThinGap = 0.07
    static let textCapHeight: CGFloat = 0.70
    /// The font size of a name set in place of a mark, per point of the mark's height.
    static let textSizePerHeight: CGFloat = 0.9

    /// The least thin stroke, and the least space, in points, for lettering `height` tall on this ground.
    static func minimum(height: CGFloat, ground: MarkGround) -> Double {
        if ground == .light || ground == .dark { return minStroke }
        return max(minStroke, strokePerEdge * Double(edgeWidth(height: height)))
    }

    /// The height a mark of this shape actually gets in a box `height` tall and at most `maxWidth` wide.
    static func renderedHeight(height: CGFloat, maxWidth: CGFloat, aspect: CGFloat) -> CGFloat {
        aspect > 0 ? min(height, maxWidth / aspect) : height
    }

    /// The font size a name gets in the same box: `textWidth` is its width per point of font size.
    static func textSize(height: CGFloat, maxWidth: CGFloat, textWidth: CGFloat) -> CGFloat {
        let size = height * textSizePerHeight
        return textWidth > 0 ? min(size, maxWidth / textWidth) : size
    }

    /// How a make is printed in a box: its vector when the vector's thin strokes and tight spaces both render at
    /// the minimum or more; else its name in the same chrome when the name's do; else its name as plain text in the
    /// line's own style. (The catalogue holds one form per make, so there is no compact mark to step down to.)
    static func form(thinStroke: Double?, thinGap: Double?, aspect: CGFloat, textWidth: CGFloat, height: CGFloat,
                     maxWidth: CGFloat, ground: MarkGround) -> MarkForm {
        let drawn = renderedHeight(height: height, maxWidth: maxWidth, aspect: aspect)
        let least = minimum(height: drawn, ground: ground)
        if let thinStroke, thinStroke * Double(drawn) >= least, (thinGap ?? .infinity) * Double(drawn) >= least {
            return .vector(height: drawn)
        }
        let size = textSize(height: height, maxWidth: maxWidth, textWidth: textWidth)
        let leastText = minimum(height: size * textCapHeight, ground: ground)
        if textThinStroke * Double(size) >= leastText, textThinGap * Double(size) >= leastText {
            return .chromeText(size: size)
        }
        return .plainText
    }

    /// The face a name is set in when it stands in for a mark: the app's headline face (rounded, bold).
    static func nameFont(size: CGFloat) -> UIFont {
        let base = UIFont.systemFont(ofSize: size, weight: .bold)
        return base.fontDescriptor.withDesign(.rounded).map { UIFont(descriptor: $0, size: size) } ?? base
    }

    /// The width of a name in the name face per point of font size. Measured at the smallest size a chrome name is
    /// set at (minStroke / textThinGap), where the system face is spaced widest, so the name fits its box at every
    /// larger size too.
    static func textWidth(_ label: String) -> CGFloat {
        let size = CGFloat(minStroke / min(textThinStroke, textThinGap))
        return (label as NSString).size(withAttributes: [.font: nameFont(size: size)]).width / size
    }

    // MARK: Colour

    /// The horizon line's thickness, as a share of a line of lettering.
    static let horizonLine = 0.07

    /// The chrome's stops down the mark: for each line of lettering a sky, a hard horizon and a ground. The horizon
    /// is a step, not a ramp. `ground` marks the stops that take the finish's warmth.
    static func stops(_ finish: MarkFinish, horizon h: Double, lines: [MarkLine] = [])
        -> [(luminance: Double, at: Double, ground: Bool)] {
        let spans = lines.isEmpty ? [MarkLine(top: 0, bottom: 1)] : lines
        let half = horizonLine / 2
        return spans.flatMap { span -> [(luminance: Double, at: Double, ground: Bool)] in
            func at(_ t: Double) -> Double {
                min(1, max(0, span.top + min(1, max(0, t)) * (span.bottom - span.top)))
            }
            return [
                (finish.skyTop, at(0), false),
                (finish.skyLow, at(h - half), false),
                (finish.horizon, at(h - half), false),
                (finish.horizon, at(h + half), false),
                (finish.groundHigh, at(h + half), true),
                (finish.groundLow, at(1), true),
            ]
        }
    }

    /// Linear-light RGB of the given relative luminance, leaning warm by `warmth` (0 is neutral grey). The lean
    /// moves red up and blue down and keeps the luminance.
    static func tint(luminance: Double, warmth: Double) -> (r: Double, g: Double, b: Double) {
        let l = min(1, max(0, luminance))
        let r = 1 + 0.30 * warmth, b = 1 - 0.50 * warmth
        let k = l / (0.2126 * r + 0.7152 + 0.0722 * b)
        return (min(1, k * r), min(1, k), min(1, k * b))
    }
}

/// How a make is printed at one size on one ground (MarkFinishRule.form).
enum MarkForm: Equatable, Sendable {
    case vector(height: CGFloat)
    case chromeText(size: CGFloat)
    case plainText
}

/// What the chrome is cut from: a vector asset, or a name set in the bold system face.
enum MarkMask: Equatable, Sendable {
    case asset(String)
    case text(String, size: CGFloat)
}

/// A mask drawn in chrome at whatever size its parent gives it (an asset keeps its own shape).
struct MarkChrome: View {
    let shape: MarkMask
    /// The mark's printed height, which sets whether the reflection moves.
    let height: CGFloat
    /// The height of the lettering, which sets the keyline's reach: the mark's height, or a name's capital height.
    let lettering: CGFloat
    /// The mark's lines of lettering (MarkGeometry.lines); empty for one line.
    let lines: [MarkLine]

    init(asset: String, height: CGFloat, lines: [MarkLine] = []) {
        shape = .asset(asset); self.height = height; lettering = height; self.lines = lines
    }
    init(text: String, size: CGFloat) {
        shape = .text(text, size: size); height = size; lettering = size * MarkFinishRule.textCapHeight; lines = []
    }

    @Environment(\.markGround) private var ground
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var tilt = FoilLight.shared
    @State private var attached = false

    var body: some View {
        let finish = MarkFinishRule.finish(for: ground)
        // The foil gallery's screenshot light (NUKE_DEBUG_FOIL_LIGHT, DEBUG only) holds the reflection too.
        let held = FoilGalleryView.debugLight
        let follows = MarkFinishRule.follows(height: height, reduceMotion: reduceMotion, held: held != nil)
        let light = held ?? (follows ? tilt.vector : FoilLight.rest)
        let reach = MarkFinishRule.edgeWidth(height: lettering)
        ZStack {
            // The keyline: the same mask, set out in eight directions under the body. Not a shadow.
            ForEach(0..<8, id: \.self) { i in
                let a = Double(i) * .pi / 4
                mask.foregroundStyle(Self.grey(finish.edge))
                    .offset(x: cos(a) * reach, y: sin(a) * reach)
            }
            // The bevel: a bright edge to the left, the top left and the top, half as far out, so the keyline
            // shows whole only at the bottom right.
            if let specular = finish.specular {
                ForEach(4..<7, id: \.self) { i in
                    let a = Double(i) * .pi / 4
                    mask.foregroundStyle(Self.grey(specular))
                        .offset(x: cos(a) * reach / 2, y: sin(a) * reach / 2)
                }
            }
            mask.foregroundStyle(.clear)
                .overlay {
                    ZStack {
                        LinearGradient(stops: Self.gradient(finish, light: light, lines: lines),
                                       startPoint: .top, endPoint: .bottom)
                        LinearGradient(stops: Self.highlight(finish, light: light),
                                       startPoint: UnitPoint(x: 0, y: 0.15), endPoint: UnitPoint(x: 1, y: 0.85))
                    }
                    .mask(mask)
                }
        }
        .onAppear { reconcile(follows: follows) }
        .onChange(of: follows) { _, now in reconcile(follows: now) }
        .onDisappear { reconcile(follows: false) }
    }

    /// Takes or gives back the motion source so the subscription matches `follows` (MarkFinishRule.motionChange).
    private func reconcile(follows: Bool) {
        switch MarkFinishRule.motionChange(follows: follows, attached: attached) {
        case .attach: attached = true; tilt.attach()
        case .detach: attached = false; tilt.detach()
        case .none: break
        }
    }

    @ViewBuilder private var mask: some View {
        switch shape {
        case .asset(let asset):
            Image(asset).renderingMode(.template).resizable().scaledToFit()
        case .text(let label, let size):
            Text(label).font(.system(size: size, weight: .bold, design: .rounded)).lineLimit(1).fixedSize() // native-first-allow: a name standing in for a vector is sized by the mark's box, as the vector is
        }
    }

    static func gradient(_ finish: MarkFinish, light: CGPoint, lines: [MarkLine] = []) -> [Gradient.Stop] {
        MarkFinishRule.stops(finish, horizon: MarkFinishRule.horizon(light: light), lines: lines)
            .map { Gradient.Stop(color: colour($0.luminance, warmth: $0.ground ? finish.warmth : 0), location: $0.at) }
    }

    static func highlight(_ finish: MarkFinish, light: CGPoint) -> [Gradient.Stop] {
        let c = MarkFinishRule.highlightCentre(light: light)
        let half = 0.07
        return [
            Gradient.Stop(color: .white.opacity(0), location: min(1, max(0, c - half))),
            Gradient.Stop(color: .white.opacity(finish.highlight), location: min(1, max(0, c))),
            Gradient.Stop(color: .white.opacity(0), location: min(1, max(0, c + half))),
        ]
    }

    /// A neutral grey of the given relative luminance (sRGB transfer).
    static func grey(_ luminance: Double) -> Color { colour(luminance, warmth: 0) }

    /// A colour of the given relative luminance, leaning warm by `warmth` (MarkFinishRule.tint, sRGB transfer).
    static func colour(_ luminance: Double, warmth: Double) -> Color {
        func encoded(_ l: Double) -> Double { l <= 0.0031308 ? 12.92 * l : 1.055 * pow(l, 1 / 2.4) - 0.055 }
        let t = MarkFinishRule.tint(luminance: luminance, warmth: warmth)
        return Color(red: encoded(t.r), green: encoded(t.g), blue: encoded(t.b)) // native-first-allow: the chrome finish's stops are the luminances MarkFinishTests holds
    }
}
