// GlassCardScreen.swift — the glass card, and every piece of it alone.

import SwiftUI

/// The whole card, then each piece cut out of it with the way it is finished. Lean the phone and the light crosses them all;
/// open one to turn it with a finger and to look closer.
struct GlassCardScreen: View {
    var key = "dark-metal"
    @State private var face: GlassCardFace?
    @State private var missing = false
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        ScrollView {
            if let face {
                let glass = Set(face.regions.map(\.piece))
                LazyVStack(alignment: .leading, spacing: 28) {
                    link(face, nil) { GlassCardView(face: face) }
                    // FoilLight rests in Low Power Mode too.
                    Text((still || ProcessInfo.processInfo.isLowPowerModeEnabled ? "" : "Lean the phone to move the light. ") + "Tap the card or a piece to turn it with your finger.")
                        .font(.subheadline).foregroundStyle(.secondary)
                    Text("Glass").font(.title2.bold())
                    ForEach(face.pieces.filter { glass.contains($0.id) }) { p in
                        link(face, p) {
                            VStack(alignment: .leading, spacing: 10) {
                                GlassCardView(face: face, pieces: [p.id], window: face.window(of: p))
                                    .frame(maxHeight: 250)
                                    .frame(maxWidth: .infinity)
                                    .accessibilityHidden(true)    // its name follows in words
                                GlassCardFacts(piece: p)
                            }
                        }
                    }
                    Text("Solid ink").font(.title2.bold())
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 20), GridItem(.flexible())], alignment: .leading, spacing: 24) {
                        ForEach(face.pieces.filter { !glass.contains($0.id) }) { p in
                            link(face, p) {
                                VStack(alignment: .leading, spacing: 8) {
                                    GlassCardView(face: face, pieces: [p.id], window: face.window(of: p))
                                        .frame(maxHeight: 60, alignment: .leading)
                                        .accessibilityHidden(true)
                                    Text(p.name).font(.subheadline.weight(.semibold))
                                    Text(p.place).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
                .padding()
            } else if missing {
                ContentUnavailableView("This card isn't in the app", systemImage: "rectangle.portrait.slash")
            }
        }
        .glassCardsFollowPhone()
        .navigationTitle("Liquid Glass card")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            // Once. This runs again when the page comes back under a swipe, and a new face then makes every link anew while the
            // finger still moves: the swipe can snap back.
            guard face == nil else { return }
            face = await GlassCardFace.named(key)
            missing = face == nil
        }
    }

    private func link<V: View>(_ face: GlassCardFace, _ piece: GlassCardFace.Piece?, @ViewBuilder _ label: () -> V) -> some View {
        NavigationLink { GlassCardCloseUp(face: face, piece: piece) } label: { label().multilineTextAlignment(.leading).contentShape(.rect) }
            .buttonStyle(.plain)
            .accessibilityIdentifier("glass.\(piece?.id ?? "card")")
    }
}

/// One piece, or the whole card, as large as the screen takes it. A finger turns it, a double tap looks closer.
struct GlassCardCloseUp: View {
    let face: GlassCardFace
    let piece: GlassCardFace.Piece?

    /// Set while a finger turns the piece; otherwise the phone does.
    @State private var turned: SIMD2<Float>?
    @State private var near: CGRect?

    private var whole: CGRect { piece.map(face.window(of:)) ?? CGRect(origin: .zero, size: face.size) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            GeometryReader { g in
                GlassCardView(face: face, pieces: piece.map { [$0.id] }, window: near ?? whole)
                    .transformEnvironment(\.glassCardTilt) { if let turned { $0 = turned } }
                    .contentShape(.rect)
                    .gesture(GlassCardTurn { finger in
                        // As far as a hand would turn it: 28 degrees from one side to the other.
                        turned = finger.map { at in
                            let x = at.x / max(g.size.width, 1) * 2 - 1, y = at.y / max(g.size.height, 1) * 2 - 1
                            return SIMD2(Float(min(max(x, -1), 1)) * 14, Float(min(max(-y, -1), 1)) * 14)
                        }
                    })
                    .onTapGesture(count: 2) { p in
                        guard near == nil else { near = nil; return }
                        near = Self.third(of: whole, around: CGPoint(x: p.x / max(g.size.width, 1), y: p.y / max(g.size.height, 1)))
                    }
            }
            .aspectRatio(whole.width / whole.height, contentMode: .fit)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            // The words take the room they need first and the card what is left. This page does not scroll, so the words stop
            // growing before the card is gone; the list shows the same words at any size.
            VStack(alignment: .leading, spacing: 16) {
                if let piece { GlassCardFacts(piece: piece) }
                Text("Drag to turn it. Double-tap to look closer.").font(.footnote).foregroundStyle(.secondary)
            }
            .dynamicTypeSize(...DynamicTypeSize.accessibility3)
            .layoutPriority(1)
        }
        .padding()
        .glassCardsFollowPhone()    // a pushed page does not get the environment of the page that opened it
        .navigationTitle(piece?.name ?? face.title)
        .navigationBarTitleDisplayMode(.inline)
    }

    /// A window a third as wide and as high, centred on a point given in parts of the whole, and never past its edges.
    private static func third(of r: CGRect, around at: CGPoint) -> CGRect {
        let w = r.width / 3, h = r.height / 3
        let x = r.minX + at.x * r.width - w / 2, y = r.minY + at.y * r.height - h / 2
        return CGRect(x: min(max(x, r.minX), r.maxX - w), y: min(max(y, r.minY), r.maxY - h), width: w, height: h)
    }
}

/// A finger turning the card. A page can be swiped back from anywhere on it, and the sheet it may be in can be pulled closed from
/// anywhere too, so every drag around the card waits for this one (as the market chart's `MarketScrub` does with the swipe back).
/// A swipe from the screen's edge still goes back.
private struct GlassCardTurn: UIGestureRecognizerRepresentable {
    /// Where the finger is on the card, nil once it lifts.
    let turn: (CGPoint?) -> Void

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizer(_ pan: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            var next: UIResponder? = pan.view
            while let responder = next, !(responder is UINavigationController) { next = responder.next }
            if other === (next as? UINavigationController)?.interactiveContentPopGestureRecognizer { return true }
            return other is UIPanGestureRecognizer && !(other is UIScreenEdgePanGestureRecognizer)
        }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        return pan
    }

    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
        switch pan.state {
        case .began, .changed: turn(context.converter.location(in: .local))
        default: turn(nil)
        }
    }
}

/// A piece's name, its place in the card's anatomy and how it is finished.
private struct GlassCardFacts: View {
    let piece: GlassCardFace.Piece

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(piece.name).font(.headline)
            Text(piece.finish).font(.subheadline)
            Text(piece.place).font(.caption).foregroundStyle(.secondary)
        }
    }
}

extension GlassCardFace.Piece {
    /// "Zone 12, 5.1 x 5.1 mm"
    var place: String {
        let mm = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(0 ... 1))
        return "Zone \(zone), \(Double(box[2]).formatted(mm)) × \(Double(box[3]).formatted(mm)) mm"
    }
}
