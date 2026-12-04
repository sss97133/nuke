// MarkFinish.swift — how a make's mark is printed. Owner, 2026-12-04: "the vector assets need to be aware what they
// are overlay on.. the blue ford, is stupid. it should be liquid metal or chrome metal and should reflect and be
// accelerometer run... the blue should not even really be an option... the vector assets should never have
// legibility issues".
//
// A mark is a mask, never its own colours. The mask is filled with chrome (a sky band, a horizon line, a ground band)
// in one of two tones, and carries an edge of the opposite tone cut from the same mask, so the body or the edge
// reads on any ground. The horizon and a highlight follow how the phone is held (FoilLight, the card foil's motion
// source); they rest under Reduce Motion, in Low Power Mode and on small marks.
//
// The numbers here are relative luminances (0 black ... 1 white, linear light). The legibility rule is held by
// MarkFinishTests: at every ground luminance the body or the edge keeps 3:1 against the ground.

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
    enum Tone: Equatable, Sendable { case light, dark }
    let tone: Tone
    /// The sky band: the mask's top edge, and its brightest just above the horizon.
    let skyTop: Double
    let skyLow: Double
    /// The ground band: just under the horizon, and the mask's bottom edge.
    let groundHigh: Double
    let groundLow: Double
    /// The horizon line: a thin accent, dark on light chrome and a glint on dark chrome.
    let horizon: Double
    /// The edge cut from the same mask, in the opposite tone.
    let edge: Double
    /// How strong the moving highlight is (white, 0...1).
    let highlight: Double

    /// Reads on dark grounds by its body and on light grounds by its dark edge.
    static let lightChrome = MarkFinish(tone: .light, skyTop: 0.78, skyLow: 0.97, groundHigh: 0.62, groundLow: 0.86,
                                        horizon: 0.10, edge: 0.02, highlight: 0.9)
    /// Reads on light grounds by its body and on dark grounds by its light edge.
    static let darkChrome = MarkFinish(tone: .dark, skyTop: 0.012, skyLow: 0.05, groundHigh: 0.008, groundLow: 0.04,
                                       horizon: 0.45, edge: 0.95, highlight: 0.3)

    /// The bands that make up the mark's area. The horizon line and the highlight are thin accents and are left out.
    var bands: [Double] { [skyTop, skyLow, groundHigh, groundLow] }

    /// The body's worst contrast against a ground: the band closest to the ground's luminance.
    func bodyContrast(onGround ground: Double) -> Double {
        bands.map { MarkFinishRule.contrast($0, ground) }.min() ?? 1
    }

    func edgeContrast(onGround ground: Double) -> Double { MarkFinishRule.contrast(edge, ground) }

    /// What the eye gets on this ground: the body, or failing that the edge.
    func legibility(onGround ground: Double) -> Double {
        max(bodyContrast(onGround: ground), edgeContrast(onGround: ground))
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

    /// The finish for a ground whose luminance is known.
    static func finish(groundLuminance: Double) -> MarkFinish {
        groundLuminance >= turn ? .darkChrome : .lightChrome
    }

    /// The finish for what the call site said about its ground. A photograph and an unknown ground take light chrome
    /// with its dark edge: the outlined-caption method, which reads on any ground.
    static func finish(for ground: MarkGround) -> MarkFinish {
        ground == .light ? .darkChrome : .lightChrome
    }

    /// Whether the reflection follows the phone.
    static func follows(height: CGFloat, reduceMotion: Bool, held: Bool) -> Bool {
        height >= movingHeight && !reduceMotion && !held
    }

    /// Where the horizon sits down the mark (0 top ... 1 bottom) for a light position (FoilLight.vector, -1.4...1.4).
    static func horizon(light: CGPoint) -> Double {
        min(0.72, max(0.28, 0.5 + Double(light.y) * 0.14))
    }

    /// Where the highlight crosses the mark (0 leading ... 1 trailing) for a light position.
    static func highlightCentre(light: CGPoint) -> Double {
        min(1.1, max(-0.1, 0.5 + Double(light.x) * 0.36))
    }

    /// The edge's reach in points for a mark of this height: a hairline that grows with the mark.
    static func edgeWidth(height: CGFloat) -> CGFloat {
        min(1.5, max(0.5, height / 22))
    }

    // MARK: Minimum size

    /// The least a mark's thin strokes may render, in points: a pixel and a half on a 2x screen. On a named ground
    /// the body carries the contrast and this is the whole rule.
    static let minStroke = 0.75
    /// On a photograph or an unknown ground the edge may carry the contrast, and it sits on both sides of every
    /// stroke: a stroke must be at least this many times the edge's reach, or the edge is most of what is drawn.
    static let strokePerEdge = 1.5
    /// The thin stroke of the bold system face per point of font size (MarkFinishTests measures every make's name).
    static let textThinStroke = 0.095
    /// The font size of a name set in place of a mark, per point of the mark's height.
    static let textSizePerHeight: CGFloat = 0.9

    /// The least thin stroke, in points, for a mark or a name drawn `height` tall on this ground.
    static func minimumStroke(height: CGFloat, ground: MarkGround) -> Double {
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

    /// How a make is printed in a box: its vector when the vector's thin strokes render at the minimum or more; else
    /// its name in the same chrome when the name's strokes do; else its name as plain text in the line's own style.
    /// (The catalogue holds one form per make, so there is no compact mark to step down to.)
    static func form(thinStroke: Double?, aspect: CGFloat, textWidth: CGFloat, height: CGFloat, maxWidth: CGFloat,
                     ground: MarkGround) -> MarkForm {
        let drawn = renderedHeight(height: height, maxWidth: maxWidth, aspect: aspect)
        if let thinStroke, thinStroke * Double(drawn) >= minimumStroke(height: drawn, ground: ground) {
            return .vector(height: drawn)
        }
        let size = textSize(height: height, maxWidth: maxWidth, textWidth: textWidth)
        if textThinStroke * Double(size) >= minimumStroke(height: size, ground: ground) { return .chromeText(size: size) }
        return .plainText
    }

    /// The width of a name in the bold system face per point of font size. Measured at the smallest size a chrome
    /// name is set at (minStroke / textThinStroke, about 8 pt), where the system face is spaced widest, so the name
    /// fits its box at every larger size too.
    static func textWidth(_ label: String) -> CGFloat {
        let size = CGFloat(minStroke / textThinStroke)
        return (label as NSString).size(withAttributes: [.font: UIFont.systemFont(ofSize: size, weight: .bold)]).width / size
    }

    /// The chrome's stops down the mark.
    static func stops(_ finish: MarkFinish, horizon h: Double) -> [(luminance: Double, at: Double)] {
        let line = 0.035
        return [
            (finish.skyTop, 0),
            (finish.skyLow, max(0, h - line)),
            (finish.horizon, h),
            (finish.groundHigh, min(1, h + line)),
            (finish.groundLow, 1),
        ]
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
    /// The mark's printed height, which sets the edge's width and whether the reflection moves.
    let height: CGFloat

    init(asset: String, height: CGFloat) { shape = .asset(asset); self.height = height }
    init(text: String, size: CGFloat) { shape = .text(text, size: size); height = size }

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
        let reach = MarkFinishRule.edgeWidth(height: height)
        ZStack {
            // The edge: the same mask, set out in eight directions under the body. Not a shadow.
            ForEach(0..<8, id: \.self) { i in
                let a = Double(i) * .pi / 4
                mask.foregroundStyle(Self.grey(finish.edge))
                    .offset(x: cos(a) * reach, y: sin(a) * reach)
            }
            mask.foregroundStyle(.clear)
                .overlay {
                    ZStack {
                        LinearGradient(stops: Self.gradient(finish, light: light), startPoint: .top, endPoint: .bottom)
                        LinearGradient(stops: Self.highlight(finish, light: light),
                                       startPoint: UnitPoint(x: 0, y: 0.15), endPoint: UnitPoint(x: 1, y: 0.85))
                    }
                    .mask(mask)
                }
        }
        .onAppear { if follows && !attached { attached = true; tilt.attach() } }
        .onDisappear { if attached { attached = false; tilt.detach() } }
    }

    @ViewBuilder private var mask: some View {
        switch shape {
        case .asset(let asset):
            Image(asset).renderingMode(.template).resizable().scaledToFit()
        case .text(let label, let size):
            Text(label).font(.system(size: size, weight: .bold)).lineLimit(1).fixedSize() // native-first-allow: a name standing in for a vector is sized by the mark's box, as the vector is
        }
    }

    static func gradient(_ finish: MarkFinish, light: CGPoint) -> [Gradient.Stop] {
        MarkFinishRule.stops(finish, horizon: MarkFinishRule.horizon(light: light))
            .map { Gradient.Stop(color: grey($0.luminance), location: $0.at) }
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
    static func grey(_ luminance: Double) -> Color {
        let l = min(1, max(0, luminance))
        let v = l <= 0.0031308 ? 12.92 * l : 1.055 * pow(l, 1 / 2.4) - 0.055
        return Color(white: v) // native-first-allow: the chrome finish's stops are the luminances MarkFinishTests holds
    }
}
