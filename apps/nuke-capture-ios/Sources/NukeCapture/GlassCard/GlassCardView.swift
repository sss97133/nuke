// GlassCardView.swift — the glass card on screen: our cut glass, Apple's glass on the smooth plates, solid ink on top.

import MetalKit
import SwiftUI

extension EnvironmentValues {
    /// How the glass cards below lean, degrees: x right side away, y top side away. Only the lit glass reads it, so a moving
    /// phone redraws the light and nothing else.
    @Entry var glassCardTilt = GlassCardView.rest
}

/// A card face, or some of its pieces, as glass. On the whole card the smooth plates also carry Apple's own glass in their own
/// outlines, so they bend what is under them and catch the light the way the system's controls do.
struct GlassCardView: View {
    let face: GlassCardFace
    /// nil: the whole card. Otherwise these pieces alone, cut out with the sheet they lie on.
    var pieces: Set<String>? = nil
    /// The part of the card in view, card mm. nil: all of it.
    var window: CGRect? = nil
    var systemGlass = true
    /// Called when the glass is worked out and on screen.
    var onReady: () -> Void = {}
    /// Called when there is no glass to show: no Metal, or no memory for it.
    var onFailed: () -> Void = {}

    /// The lean a card in the hand rests at.
    nonisolated static let rest = SIMD2<Float>(-1.6, 8.2)

    /// What was worked out last, so a card is there at once when its page comes back. The oldest go first past 300 MB (a whole
    /// card's maps take about 85), and the system clears it when memory runs short.
    private static let recent: NSCache<NSString, GlassCardScene> = {
        let kept = NSCache<NSString, GlassCardScene>()
        kept.totalCostLimit = 300 << 20
        return kept
    }()

    @Environment(\.displayScale) private var displayScale
    @Environment(\.accessibilityReduceTransparency) private var solid
    @State private var ready: Ready?

    private var view: CGRect { window ?? CGRect(origin: .zero, size: face.size) }

    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .topLeading) {
                if let ready {    // glass, plates and ink always show the same window, also while a new one is being worked out
                    let u = g.size.width / ready.window.width
                    GlassCardSurface(scene: ready.scene)
                    // A piece alone has nothing under it for Apple's glass to bend, and in thin parts that glass then shows creases.
                    if systemGlass, !solid, pieces == nil, !face.panes.isEmpty { GlassCardPlates(face: face, window: ready.window, u: u) }
                    GlassCardLetters(letters: face.letters.filter { t in pieces.map { $0.contains(t.piece) } ?? true }, window: ready.window, u: u)
                }
            }
            .frame(width: g.size.width, height: g.size.height, alignment: .topLeading)
            .task(id: Size(face: face.key, width: g.size.width, scale: displayScale, window: view)) {
                let card = face, only = pieces, part = view, scale = g.size.width / view.width * displayScale
                guard scale > 0 else { return }
                let same = "\(card.key) \(only?.sorted() ?? []) \(part) \(scale)" as NSString
                var scene = Self.recent.object(forKey: same)
                if scene == nil {
                    scene = await Task.detached(priority: .userInitiated) { GlassCardScene(face: card, pieces: only, window: part, scale: scale) }.value
                    if let scene { Self.recent.setObject(scene, forKey: same, cost: scene.weight) }
                }
                guard !Task.isCancelled else { return }
                guard let scene else { return onFailed() }
                ready = Ready(scene: scene, window: part)
                onReady()
            }
            .onDisappear { ready = nil }    // off screen it stays only as long as `recent` has room for it
        }
        .aspectRatio(view.width / view.height, contentMode: .fit)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name)
    }

    /// What a screen reader says: the one piece's name, or the card's.
    private var name: String {
        guard let pieces, let piece = face.pieces.first(where: { pieces.contains($0.id) }) else { return face.title }
        return piece.name
    }

    private struct Size: Equatable { let face: String, width: CGFloat, scale: CGFloat, window: CGRect }
    private struct Ready { let scene: GlassCardScene, window: CGRect }
}

/// The lit glass itself: a Metal layer that draws only when the light or the card changes.
private struct GlassCardSurface: UIViewRepresentable {
    let scene: GlassCardScene
    @Environment(\.glassCardTilt) private var tilt

    func makeUIView(context: Context) -> GlassCardMetalView { GlassCardMetalView() }
    func updateUIView(_ view: GlassCardMetalView, context: Context) { view.show(scene, tilt: tilt) }
}

final class GlassCardMetalView: MTKView, MTKViewDelegate {
    private var card: GlassCardScene?
    private var tilt = SIMD2<Float>()

    init() {
        super.init(frame: .zero, device: GlassCardEngine.shared?.device)
        colorPixelFormat = .rgba16Float
        clearColor = MTLClearColorMake(0, 0, 0, 0)
        isPaused = true
        enableSetNeedsDisplay = true
        autoResizeDrawable = false
        isOpaque = false
        backgroundColor = .clear
        isUserInteractionEnabled = false
        delegate = self
        // Highlights may go brighter than white where the screen can: glints on real foil do.
        if let layer = self.layer as? CAMetalLayer {
            layer.isOpaque = false
            layer.colorspace = CGColorSpace(name: CGColorSpace.extendedLinearSRGB)
            layer.wantsExtendedDynamicRangeContent = true
        }
    }

    @available(*, unavailable) required init(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func show(_ next: GlassCardScene, tilt lean: SIMD2<Float>) {
        guard next !== card || lean != tilt else { return }
        if next !== card { drawableSize = CGSize(width: next.width, height: next.height) }
        card = next
        tilt = lean
        setNeedsDisplay()
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        guard let card, let target = currentRenderPassDescriptor, let drawable = currentDrawable else { return }
        let room = Float(window?.screen.currentEDRHeadroom ?? 1)
        card.draw(tilt: tilt, headroom: min(room, 1.8), on: target, present: drawable)
    }
}

/// Apple's glass, cut to the smooth plates' own outlines.
private struct GlassCardPlates: View {
    let face: GlassCardFace
    let window: CGRect
    let u: CGFloat

    var body: some View {
        let panes = face.panes.filter { $0.outline.boundingRect.intersects(window) }
        GlassEffectContainer(spacing: 0) {
            ZStack(alignment: .topLeading) {
                ForEach(panes, id: \.piece) { pane in
                    let box = pane.outline.boundingRect
                    Color.clear
                        .frame(width: box.width * u, height: box.height * u)
                        .glassEffect(.clear, in: GlassCardOutline(path: pane.outline, box: box)) // native-first-allow: the glass card is card artwork in Apple's glass (owner, 2026-12-31)
                        .offset(x: (box.minX - window.minX) * u, y: (box.minY - window.minY) * u)
                }
            }
            .frame(width: window.width * u, height: window.height * u, alignment: .topLeading)
        }
        .clipped()    // a closer look shows part of a plate: its glass ends where the picture does. Inside the container this does nothing
        .allowsHitTesting(false)
    }
}

/// A part's outline, stretched from its box on the card to the view's rect.
struct GlassCardOutline: Shape {
    let path: Path
    let box: CGRect

    func path(in rect: CGRect) -> Path {
        guard box.width > 0, box.height > 0 else { return Path() }
        return path.applying(CGAffineTransform(translationX: rect.minX, y: rect.minY).scaledBy(x: rect.width / box.width, y: rect.height / box.height).translatedBy(x: -box.minX, y: -box.minY))
    }
}

/// The lettering and the stamp: solid ink with its edge, drawn from outlines so it stays sharp at any size.
private struct GlassCardLetters: View {
    let letters: [GlassCardFace.Letter]
    let window: CGRect
    let u: CGFloat

    var body: some View {
        Canvas { c, _ in
            c.scaleBy(x: u, y: u)
            c.translateBy(x: -window.minX, y: -window.minY)
            for t in letters {
                if let edge = t.edge {
                    let pen = StrokeStyle(lineWidth: t.edgeWidth * 2, lineCap: .round, lineJoin: .round)
                    for o in t.outlines { c.stroke(o, with: .color(edge), style: pen) }
                }
                if let run = t.run {
                    for o in t.outlines { c.fill(o, with: .linearGradient(run.gradient, startPoint: run.from, endPoint: run.to)) }
                } else if let ink = t.ink {
                    for o in t.outlines { c.fill(o, with: .color(ink)) }
                }
            }
        }
        .allowsHitTesting(false)
    }
}
